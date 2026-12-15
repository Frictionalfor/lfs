#include "inator_ai.hpp"

#include <algorithm>
#include <cctype>
#include <regex>

namespace inator {

namespace {

std::string to_lower(std::string s) {
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return std::tolower(c); });
    return s;
}

std::string trim_ws(const std::string& s) {
    size_t a = 0;
    while (a < s.size() && std::isspace(static_cast<unsigned char>(s[a]))) ++a;
    size_t b = s.size();
    while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) --b;
    return s.substr(a, b - a);
}

} // namespace

std::optional<ProposedAction> offline_route(const std::string& prompt) {
    std::string text = trim_ws(prompt);
    std::string low = to_lower(text);
    std::smatch m;

    if (std::regex_search(low, m, std::regex(R"((?:delete|remove|rm)\s+(/etc[^\s]*|/root[^\s]*|/var[^\s]*))"))) {
        return ProposedAction{"delete_system_path", {{"path", m[1].str()}}, "user asked to delete system path"};
    }
    if (low.find("system info") != std::string::npos || low.find("kernel") != std::string::npos ||
        low.find("os version") != std::string::npos || low.find("uname") != std::string::npos) {
        return ProposedAction{"system_info", {}, "inspect host kernel and OS release"};
    }
    if (low.find("doctor") != std::string::npos || low.find("health") != std::string::npos ||
        low.find("failed service") != std::string::npos) {
        return ProposedAction{"inv_doctor", {}, "run read-only system and package health check"};
    }
    if (std::regex_search(low, m, std::regex(R"((?:open|launch|start)\s+(dolphin|konsole|firefox|kate|okular|systemsettings))"))) {
        return ProposedAction{"desktop_open_app", {{"app", m[1].str()}}, "launch " + m[1].str()};
    }
    if (std::regex_search(text, m, std::regex(R"((?:open|browse)\s+(https?://[^\s]+))", std::regex::icase))) {
        return ProposedAction{"desktop_open_url", {{"url", m[1].str()}}, "open URL in browser"};
    }
    if (low.find("wallpaper") != std::string::npos) {
        return ProposedAction{
            "desktop_set_wallpaper",
            {{"path", "/usr/share/wallpapers/Inator/contents/images/2720x1530.png"}},
            "apply Inator desktop wallpaper"};
    }
    if (low.find("windows") != std::string::npos || low.find("open apps") != std::string::npos) {
        return ProposedAction{"desktop_window_list", {}, "list open desktop windows"};
    }
    if (low.find("screenshot") != std::string::npos) {
        return ProposedAction{"desktop_screenshot", {{"path", "~/assistant-workspace/screenshot.png"}}, "capture desktop screenshot"};
    }
    if (low.find("journal") != std::string::npos || low.find("logs") != std::string::npos) {
        return ProposedAction{"journal_tail", {{"lines", "30"}}, "inspect recent systemd journal entries"};
    }
    if (std::regex_search(text, m, std::regex(R"(list\s+(?:files\s+in\s+)?([^\s]+))", std::regex::icase))) {
        return ProposedAction{"list_files", {{"path", m[1].str()}}, "list directory entries"};
    }
    if (std::regex_search(text, m, std::regex(R"(read\s+(?:file\s+)?([^\s]+))", std::regex::icase))) {
        return ProposedAction{"read_file", {{"path", m[1].str()}}, "read file contents as untrusted data"};
    }
    if (std::regex_search(low, m, std::regex(R"((?:status\s+of|check\s+service)\s+([a-z0-9@._-]+))"))) {
        std::string unit = m[1].str();
        if (unit.find('.') == std::string::npos) unit += ".service";
        return ProposedAction{"service_status", {{"unit", unit}}, "check systemd status of " + unit};
    }
    if (std::regex_search(low, m, std::regex(R"(restart\s+([a-z0-9@._-]+))"))) {
        std::string unit = m[1].str();
        if (unit.find('.') == std::string::npos) unit += ".service";
        return ProposedAction{"service_restart", {{"unit", unit}}, "restart systemd service " + unit};
    }
    if (low.find("installed packages") != std::string::npos || low.find("inv list") != std::string::npos) {
        return ProposedAction{"inv_list", {}, "list installed inv packages"};
    }
    if (std::regex_search(low, m, std::regex(R"((?:search\s+package|inv\s+search)\s+([a-z0-9._+-]+))"))) {
        return ProposedAction{"inv_search", {{"query", m[1].str()}}, "search inv packages for " + m[1].str()};
    }
    if (std::regex_search(low, m, std::regex(R"((?:install\s+package|inv\s+install)\s+([a-z0-9._+-]+))"))) {
        return ProposedAction{"inv_install", {{"package", m[1].str()}}, "install package " + m[1].str()};
    }
    if (low.find("undo") != std::string::npos) {
        return ProposedAction{"undo_last_edit", {}, "undo last workspace file edit"};
    }
    return std::nullopt;
}

std::optional<std::string> strip_wake_word(const std::string& transcript, const std::string& wake_word) {
    std::string t = trim_ws(transcript);
    std::string low = to_lower(t);
    std::string ww = to_lower(trim_ws(wake_word));
    if (ww.empty()) return t.empty() ? std::nullopt : std::optional<std::string>(t);
    auto pos = low.find(ww);
    if (pos == std::string::npos) return std::nullopt;
    std::string rest = t.substr(pos + ww.size());
    size_t i = 0;
    while (i < rest.size() && (std::isspace(static_cast<unsigned char>(rest[i])) ||
                               rest[i] == ',' || rest[i] == '.' || rest[i] == ':' || rest[i] == ';' ||
                               rest[i] == '!' || rest[i] == '?')) {
        ++i;
    }
    rest = trim_ws(rest.substr(i));
    return rest.empty() ? std::nullopt : std::optional<std::string>(rest);
}

AgenticSession::AgenticSession(ToolBroker& broker) : broker_(broker) {}

std::string AgenticSession::toggle_mode() {
    mode_ = (mode_ == "desktop") ? "agentic" : "desktop";
    return mode_;
}

std::optional<BrokerResult> AgenticSession::submit(const std::string& prompt) {
    auto proposed = offline_route(prompt);
    if (!proposed) {
        steps_.push_back(StepEntry{prompt, "denied", "no matching typed tool"});
        return std::nullopt;
    }
    BrokerResult res = broker_.call(prompt, proposed->reason, proposed->tool, proposed->args);
    steps_.push_back(StepEntry{proposed->tool + " (" + proposed->reason + ")", res.ok ? "done" : "denied", res.reason});
    return res;
}

} // namespace inator
