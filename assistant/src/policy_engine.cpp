#include "inator_ai.hpp"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <ctime>
#include <fstream>
#include <limits.h>
#include <sstream>

namespace inator {

namespace {

std::string trim(const std::string& s) {
    size_t a = 0;
    while (a < s.size() && std::isspace(static_cast<unsigned char>(s[a]))) ++a;
    size_t b = s.size();
    while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) --b;
    return s.substr(a, b - a);
}

std::string unquote(const std::string& s) {
    std::string t = trim(s);
    if (t.size() >= 2 && t.front() == '"' && t.back() == '"') {
        return t.substr(1, t.size() - 2);
    }
    return t;
}

std::vector<std::string> parse_toml_string_array(const std::string& raw) {
    std::vector<std::string> out;
    bool in_str = false;
    std::string cur;
    for (char c : raw) {
        if (c == '"') {
            if (in_str) {
                out.push_back(cur);
                cur.clear();
            }
            in_str = !in_str;
        } else if (in_str) {
            cur.push_back(c);
        }
    }
    return out;
}

std::unordered_map<std::string, std::string> parse_simple_toml(const std::filesystem::path& path) {
    std::unordered_map<std::string, std::string> kv;
    std::ifstream ifs(path);
    std::string line, section;
    std::string pending_key, pending_val;
    bool in_array = false;

    while (std::getline(ifs, line)) {
        auto hash_pos = line.find('#');
        if (hash_pos != std::string::npos) line = line.substr(0, hash_pos);
        line = trim(line);
        if (line.empty()) continue;

        if (in_array) {
            pending_val += " " + line;
            if (line.find(']') != std::string::npos) {
                kv[pending_key] = pending_val;
                in_array = false;
                pending_key.clear();
                pending_val.clear();
            }
            continue;
        }

        if (line.front() == '[' && line.back() == ']') {
            section = trim(line.substr(1, line.size() - 2));
            continue;
        }

        auto eq = line.find('=');
        if (eq == std::string::npos) continue;
        std::string key = trim(line.substr(0, eq));
        std::string val = trim(line.substr(eq + 1));
        std::string full_key = section.empty() ? key : (section + "." + key);

        if (!val.empty() && val.front() == '[' && val.find(']') == std::string::npos) {
            in_array = true;
            pending_key = full_key;
            pending_val = val;
        } else {
            kv[full_key] = val;
        }
    }
    return kv;
}

std::filesystem::path canonical_or_lexically_normal(const std::filesystem::path& p) {
    char buf[PATH_MAX];
    if (::realpath(p.c_str(), buf) != nullptr) {
        return std::filesystem::path(buf);
    }
    std::error_code ec;
    auto weak = std::filesystem::weakly_canonical(p, ec);
    return ec ? p.lexically_normal() : weak;
}

bool is_within(const std::filesystem::path& p, const std::filesystem::path& root) {
    auto pit = p.begin();
    auto rit = root.begin();
    for (; rit != root.end(); ++rit, ++pit) {
        if (pit == p.end() || *pit != *rit) return false;
    }
    return true;
}

bool valid_pkg_name(const std::string& pkg) {
    if (pkg.empty() || pkg.size() > 64) return false;
    unsigned char first = static_cast<unsigned char>(pkg.front());
    if (!std::islower(first) && !std::isdigit(first)) return false;
    for (unsigned char c : pkg) {
        if (!(std::islower(c) || std::isdigit(c) || c == '.' || c == '_' || c == '+' || c == '-')) {
            return false;
        }
    }
    return true;
}

bool contains_tool(const std::vector<std::string>& list, const std::string& tool) {
    return std::find(list.begin(), list.end(), tool) != list.end();
}

} // namespace

PolicyEngine::PolicyEngine(
    const std::filesystem::path& policy_path,
    const std::filesystem::path& privileged_path,
    std::filesystem::path state_dir,
    std::filesystem::path home_dir,
    std::filesystem::path repo_root)
    : state_dir_(std::move(state_dir)) {
    std::filesystem::create_directories(state_dir_);

    if (home_dir.empty()) {
        const char* env_home = std::getenv("HOME");
        home_dir_ = env_home ? std::filesystem::path(env_home) : std::filesystem::current_path();
    } else {
        home_dir_ = std::move(home_dir);
    }
    home_dir_ = canonical_or_lexically_normal(home_dir_);

    if (repo_root.empty()) {
        repo_root_ = std::filesystem::current_path();
    } else {
        repo_root_ = canonical_or_lexically_normal(repo_root);
    }

    auto pol = parse_simple_toml(policy_path);
    auto priv = parse_simple_toml(privileged_path);

    if (pol.count("kill_switch.freeze_file")) freeze_file_ = unquote(pol["kill_switch.freeze_file"]);
    if (pol.count("rate_limits.tier2_burst_max")) tier2_burst_max_ = std::stoi(pol["rate_limits.tier2_burst_max"]);
    if (pol.count("rate_limits.tier2_window_seconds")) tier2_window_sec_ = std::stoi(pol["rate_limits.tier2_window_seconds"]);

    read_roots_ = parse_toml_string_array(pol["scopes.read_roots"]);
    write_roots_ = parse_toml_string_array(pol["scopes.write_roots"]);
    denied_paths_ = parse_toml_string_array(pol["scopes.denied_paths"]);
    protected_repo_paths_ = parse_toml_string_array(pol["scopes.protected_repo_paths"]);

    tier0_tools_ = parse_toml_string_array(pol["tiers.tier0_tools"]);
    tier1_tools_ = parse_toml_string_array(pol["tiers.tier1_tools"]);
    tier2_tools_ = parse_toml_string_array(pol["tiers.tier2_tools"]);
    tier3_tools_ = parse_toml_string_array(pol["tiers.tier3_tools"]);

    allowed_units_ = parse_toml_string_array(priv["operations.service_restart.allowed_units"]);
}

std::filesystem::path PolicyEngine::freeze_path() const {
    return state_dir_ / freeze_file_;
}

bool PolicyEngine::is_killed() const {
    return std::filesystem::exists(freeze_path());
}

void PolicyEngine::activate_kill_switch(const std::string& reason) const {
    std::ofstream ofs(freeze_path());
    ofs << "killed_at=" << std::time(nullptr) << "\nreason=" << reason << "\n";
}

void PolicyEngine::clear_kill_switch() const {
    std::error_code ec;
    std::filesystem::remove(freeze_path(), ec);
}

std::filesystem::path PolicyEngine::expand_path(const std::string& raw) const {
    if (raw == "~") return home_dir_;
    if (raw.rfind("~/", 0) == 0) return canonical_or_lexically_normal(home_dir_ / raw.substr(2));
    return canonical_or_lexically_normal(std::filesystem::path(raw));
}

std::optional<int> PolicyEngine::tier_for_tool(const std::string& tool) const {
    if (contains_tool(tier0_tools_, tool)) return 0;
    if (contains_tool(tier1_tools_, tool)) return 1;
    if (contains_tool(tier2_tools_, tool)) return 2;
    if (contains_tool(tier3_tools_, tool)) return 3;
    return std::nullopt;
}

std::optional<std::string> PolicyEngine::check_denied_path(const std::filesystem::path& target, bool allow_repo_read) const {
    for (const auto& raw : denied_paths_) {
        auto denied = expand_path(raw);
        if (is_within(target, denied)) {
            return "path '" + target.string() + "' is inside denied scope '" + denied.string() + "'";
        }
    }
    if (!allow_repo_read) {
        for (const auto& raw : protected_repo_paths_) {
            auto prot = canonical_or_lexically_normal(repo_root_ / raw);
            if (is_within(target, prot)) {
                return "path '" + target.string() + "' is protected assistant infrastructure";
            }
        }
    }
    if (is_within(target, canonical_or_lexically_normal(state_dir_))) {
        return "path '" + target.string() + "' is inside protected assistant state directory";
    }
    return std::nullopt;
}

std::pair<bool, std::string> PolicyEngine::validate_path(const std::string& raw, const std::string& mode) const {
    if (raw.empty() || raw.find('\0') != std::string::npos) {
        return {false, "invalid empty or NUL path"};
    }
    std::filesystem::path target = expand_path(raw);
    if (auto denied = check_denied_path(target, mode == "read")) {
        return {false, *denied};
    }
    if (mode == "read") {
        for (const auto& r : read_roots_) {
            if (is_within(target, expand_path(r))) return {true, target.string()};
        }
        return {false, "read path '" + target.string() + "' is outside allowed read_roots"};
    }
    if (mode == "write") {
        for (const auto& r : write_roots_) {
            if (is_within(target, expand_path(r))) return {true, target.string()};
        }
        return {false, "write path '" + target.string() + "' is outside allowed write_roots"};
    }
    return {false, "unknown path mode"};
}

PolicyDecision PolicyEngine::evaluate(const std::string& tool, const std::unordered_map<std::string, std::string>& args) {
    if (is_killed()) return PolicyDecision{"deny", 3, "kill switch is active", ""};

    auto tier = tier_for_tool(tool);
    if (!tier) return PolicyDecision{"deny", 3, "unknown tool '" + tool + "'", ""};
    if (*tier == 3) return PolicyDecision{"deny", 3, "tier-3 tool '" + tool + "' is denied by policy", ""};

    if (tool == "list_files" || tool == "read_file") {
        auto it = args.find("path");
        auto [ok, msg] = validate_path(it != args.end() ? it->second : "", "read");
        if (!ok) return PolicyDecision{"deny", 0, msg, ""};
        return PolicyDecision{"allow", 0, "tier-0 read within allowed scope", ""};
    }

    if (*tier == 0) return PolicyDecision{"allow", 0, "tier-0 read-only query", ""};

    if (tool == "write_workspace_file" || tool == "mkdir_workspace") {
        auto it = args.find("path");
        auto [ok, msg] = validate_path(it != args.end() ? it->second : "", "write");
        if (!ok) return PolicyDecision{"deny", 1, msg, ""};
        return PolicyDecision{"allow", 1, "tier-1 reversible change within write_roots", ""};
    }

    if (tool == "undo_last_edit") return PolicyDecision{"allow", 1, "tier-1 undo within write_roots", ""};

    if (tool == "desktop_set_wallpaper") {
        auto it = args.find("path");
        std::string raw_wp = it != args.end() ? it->second : "/usr/share/wallpapers/Inator/contents/images/2720x1530.png";
        auto wp = expand_path(raw_wp);
        if (auto denied = check_denied_path(wp, false)) {
            return PolicyDecision{"deny", 1, *denied, ""};
        }
        std::string ext = wp.extension().string();
        std::transform(ext.begin(), ext.end(), ext.begin(), [](unsigned char c) { return std::tolower(c); });
        if (ext != ".png" && ext != ".jpg" && ext != ".jpeg" && ext != ".webp") {
            return PolicyDecision{"deny", 1, "wallpaper must be a .png, .jpg, .jpeg, or .webp image", ""};
        }
        if (!is_within(wp, home_dir_) && !is_within(wp, canonical_or_lexically_normal("/usr/share/wallpapers"))) {
            return PolicyDecision{"deny", 1, "wallpaper outside allowed wallpaper roots", ""};
        }
        return PolicyDecision{"allow", 1, "tier-1 desktop wallpaper update", ""};
    }

    if (tool == "desktop_open_url") {
        auto it = args.find("url");
        std::string url = it != args.end() ? it->second : "";
        bool valid_scheme = (url.rfind("https://", 0) == 0 || url.rfind("http://", 0) == 0);
        bool has_bad_char = std::any_of(url.begin(), url.end(), [](unsigned char c) {
            return std::isspace(c) || c < 0x20;
        });
        if (!valid_scheme || has_bad_char || url.size() > 2048) {
            return PolicyDecision{"deny", 1, "desktop_open_url requires a valid http:// or https:// URL without whitespace", ""};
        }
        return PolicyDecision{"allow", 1, "tier-1 typed desktop action 'desktop_open_url'", ""};
    }

    if (tool == "desktop_open_app" || tool == "desktop_notify" || tool == "desktop_screenshot") {
        return PolicyDecision{"allow", 1, "tier-1 typed desktop action '" + tool + "'", ""};
    }

    if (*tier == 2) {
        int64_t now = static_cast<int64_t>(std::time(nullptr));
        tier2_timestamps_.erase(
            std::remove_if(tier2_timestamps_.begin(), tier2_timestamps_.end(),
                           [&](int64_t ts) { return now - ts > tier2_window_sec_; }),
            tier2_timestamps_.end());
        if (static_cast<int>(tier2_timestamps_.size()) >= tier2_burst_max_) {
            return PolicyDecision{"deny", 2, "tier-2 burst rate limit exceeded", ""};
        }

        if (tool == "inv_install") {
            auto it = args.find("package");
            std::string pkg = it != args.end() ? it->second : "";
            if (!valid_pkg_name(pkg)) return PolicyDecision{"deny", 2, "invalid package name '" + pkg + "'", ""};
            tier2_timestamps_.push_back(now);
            return PolicyDecision{"confirm", 2, "tier-2 privileged package install", "/usr/bin/inv install " + pkg};
        }

        if (tool == "service_restart") {
            auto it = args.find("unit");
            std::string unit = it != args.end() ? it->second : "";
            if (!contains_tool(allowed_units_, unit)) {
                return PolicyDecision{"deny", 2, "unit '" + unit + "' is not in privileged.toml allowed_units", ""};
            }
            tier2_timestamps_.push_back(now);
            return PolicyDecision{"confirm", 2, "tier-2 privileged service restart", "/usr/bin/systemctl restart " + unit};
        }
    }

    return PolicyDecision{"deny", 3, "no policy rule matched tool '" + tool + "'", ""};
}

} // namespace inator
