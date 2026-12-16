#include "inator_ai.hpp"

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <unistd.h>

namespace inator {

namespace {

struct CmdResult {
    bool ok = false;
    int exit_code = 127;
    std::string stdout_text;
    std::string stderr_text;
};

CmdResult run_argv(const std::vector<std::string>& argv) {
    CmdResult res;
    if (argv.empty()) return res;

    int out_pipe[2]{-1, -1};
    int err_pipe[2]{-1, -1};
    if (::pipe(out_pipe) != 0 || ::pipe(err_pipe) != 0) return res;

    pid_t pid = ::fork();
    if (pid == 0) {
        ::dup2(out_pipe[1], STDOUT_FILENO);
        ::dup2(err_pipe[1], STDERR_FILENO);
        ::close(out_pipe[0]);
        ::close(out_pipe[1]);
        ::close(err_pipe[0]);
        ::close(err_pipe[1]);

        std::vector<char*> c_args;
        c_args.reserve(argv.size() + 1);
        for (const auto& s : argv) c_args.push_back(const_cast<char*>(s.c_str()));
        c_args.push_back(nullptr);
        ::execvp(c_args[0], c_args.data());
        _exit(127);
    }

    ::close(out_pipe[1]);
    ::close(err_pipe[1]);

    auto drain = [](int fd) {
        std::string s;
        char buf[4096];
        ssize_t n;
        while ((n = ::read(fd, buf, sizeof(buf))) > 0) s.append(buf, static_cast<size_t>(n));
        ::close(fd);
        return s;
    };

    res.stdout_text = drain(out_pipe[0]);
    res.stderr_text = drain(err_pipe[0]);

    int status = 0;
    if (pid > 0 && ::waitpid(pid, &status, 0) > 0 && WIFEXITED(status)) {
        res.exit_code = WEXITSTATUS(status);
        res.ok = (res.exit_code == 0);
    }
    return res;
}

void spawn_detached(const std::vector<std::string>& argv) {
    pid_t pid = ::fork();
    if (pid == 0) {
        ::setsid();
        std::vector<char*> c_args;
        c_args.reserve(argv.size() + 1);
        for (const auto& s : argv) c_args.push_back(const_cast<char*>(s.c_str()));
        c_args.push_back(nullptr);
        ::execvp(c_args[0], c_args.data());
        _exit(127);
    }
}

} // namespace

ToolExecutor::ToolExecutor(std::filesystem::path state_dir, std::filesystem::path home_dir, bool dry_run)
    : state_dir_(std::move(state_dir)), dry_run_(dry_run) {
    snapshots_dir_ = state_dir_ / "snapshots";
    std::filesystem::create_directories(snapshots_dir_);
    if (home_dir.empty()) {
        const char* env_home = std::getenv("HOME");
        home_dir_ = env_home ? std::filesystem::path(env_home) : std::filesystem::current_path();
    } else {
        home_dir_ = std::move(home_dir);
    }
}

std::filesystem::path ToolExecutor::resolve_user_path(const std::string& raw) const {
    if (raw == "~") return home_dir_;
    if (raw.rfind("~/", 0) == 0) return home_dir_ / raw.substr(2);
    return std::filesystem::path(raw);
}

ToolOutput ToolExecutor::execute(const std::string& tool, const std::unordered_map<std::string, std::string>& args) {
    auto get_arg = [&](const std::string& k, const std::string& def = "") {
        auto it = args.find(k);
        return it != args.end() ? it->second : def;
    };

    if (tool == "system_info") {
        struct utsname u{};
        ::uname(&u);
        std::ostringstream oss;
        oss << "{\"ok\":true,\"sysname\":\"" << json_escape(u.sysname)
            << "\",\"nodename\":\"" << json_escape(u.nodename)
            << "\",\"release\":\"" << json_escape(u.release)
            << "\",\"machine\":\"" << json_escape(u.machine) << "\"}";
        return ToolOutput{true, oss.str(), "ok"};
    }

    if (tool == "list_files") {
        auto target = resolve_user_path(get_arg("path", "~"));
        if (!std::filesystem::is_directory(target)) {
            return ToolOutput{false, "{\"ok\":false,\"error\":\"not a directory\"}", "not a directory"};
        }
        std::vector<std::string> entries;
        for (const auto& entry : std::filesystem::directory_iterator(target)) {
            std::string name = entry.path().filename().string();
            if (entry.is_directory()) name += "/";
            entries.push_back(std::move(name));
        }
        std::sort(entries.begin(), entries.end());
        std::ostringstream oss;
        oss << "{\"ok\":true,\"path\":\"" << json_escape(target.string()) << "\",\"entries\":[";
        for (size_t i = 0; i < entries.size() && i < 200; ++i) {
            if (i > 0) oss << ",";
            oss << "\"" << json_escape(entries[i]) << "\"";
        }
        oss << "]}";
        return ToolOutput{true, oss.str(), "ok"};
    }

    if (tool == "read_file") {
        auto target = resolve_user_path(get_arg("path"));
        if (!std::filesystem::is_regular_file(target)) {
            return ToolOutput{false, "{\"ok\":false,\"error\":\"not a regular file\"}", "not a regular file"};
        }
        std::ifstream ifs(target, std::ios::binary);
        std::string buf(16384, '\0');
        ifs.read(buf.data(), static_cast<std::streamsize>(buf.size()));
        buf.resize(static_cast<size_t>(ifs.gcount()));
        std::ostringstream oss;
        oss << "{\"ok\":true,\"untrusted_data\":true,\"path\":\"" << json_escape(target.string())
            << "\",\"content\":\"" << json_escape(buf) << "\"}";
        return ToolOutput{true, oss.str(), "ok"};
    }

    if (tool == "service_status") {
        std::string unit = get_arg("unit", "sddm.service");
        bool valid_unit = !unit.empty() && unit.size() <= 64 &&
                          std::all_of(unit.begin(), unit.end(), [](unsigned char c) {
                              return std::isalnum(c) || c == '@' || c == '.' || c == '_' || c == '-';
                          });
        if (!valid_unit) {
            return ToolOutput{false, "{\"ok\":false,\"error\":\"invalid systemd unit name\"}", "invalid unit"};
        }
        auto r = run_argv({"systemctl", "status", "--no-pager", "--lines=15", unit});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + ",\"stdout\":\"" + json_escape(r.stdout_text) + "\"}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "journal_tail") {
        int n = 30;
        try {
            n = std::stoi(get_arg("lines", "30"));
        } catch (...) {
            n = 30;
        }
        n = std::clamp(n, 1, 200);
        auto r = run_argv({"journalctl", "-n", std::to_string(n), "--no-pager"});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + ",\"stdout\":\"" + json_escape(r.stdout_text) + "\"}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "inv_list") {
        auto r = run_argv({"inv", "list"});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + ",\"stdout\":\"" + json_escape(r.stdout_text) + "\"}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "inv_search") {
        std::string q = get_arg("query");
        if (q.empty()) return ToolOutput{false, "{\"ok\":false,\"error\":\"empty query\"}", "empty query"};
        auto r = run_argv({"inv", "search", q});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + ",\"stdout\":\"" + json_escape(r.stdout_text) + "\"}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "inv_doctor") {
        if (dry_run_) return ToolOutput{true, "{\"ok\":true,\"dry_run\":true}", "ok"};
        auto f = run_argv({"systemctl", "--failed", "--no-pager"});
        auto c = run_argv({"inv", "check"});
        return ToolOutput{true, "{\"ok\":true,\"systemd_failed\":\"" + json_escape(f.stdout_text) + "\",\"inv_check\":\"" + json_escape(c.stdout_text) + "\"}", "ok"};
    }

    if (tool == "desktop_window_list") {
        if (dry_run_) return ToolOutput{true, "{\"ok\":true,\"dry_run\":true,\"windows\":[\"konsole\",\"dolphin\"]}", "ok"};
        auto r = run_argv({"qdbus6", "org.kde.KWin", "/WindowsRunner", "org.kde.krunner1.Match", ""});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + ",\"stdout\":\"" + json_escape(r.stdout_text) + "\"}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "mkdir_workspace") {
        auto target = resolve_user_path(get_arg("path"));
        bool created = std::filesystem::create_directories(target);
        return ToolOutput{true, "{\"ok\":true,\"created\":" + std::string(created ? "true" : "false") + "}", "ok"};
    }

    if (tool == "write_workspace_file") {
        auto target = resolve_user_path(get_arg("path"));
        std::string content = get_arg("content");
        if (target.has_parent_path()) std::filesystem::create_directories(target.parent_path());

        auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                      std::chrono::system_clock::now().time_since_epoch())
                      .count();
        std::string snap_id = std::to_string(ms);
        bool existed = std::filesystem::exists(target);
        std::filesystem::path bak = snapshots_dir_ / (snap_id + ".bak");
        if (existed) std::filesystem::copy_file(target, bak, std::filesystem::copy_options::overwrite_existing);

        std::ofstream meta(snapshots_dir_ / (snap_id + ".meta"));
        meta << (existed ? "1" : "0") << "\n" << target.string() << "\n" << bak.string() << "\n";

        std::ofstream out(target, std::ios::binary);
        out << content;
        return ToolOutput{true, "{\"ok\":true,\"snapshot\":\"" + snap_id + "\"}", "ok"};
    }

    if (tool == "undo_last_edit") {
        std::vector<std::filesystem::path> metas;
        for (const auto& e : std::filesystem::directory_iterator(snapshots_dir_)) {
            if (e.path().extension() == ".meta") metas.push_back(e.path());
        }
        if (metas.empty()) return ToolOutput{false, "{\"ok\":false,\"error\":\"no snapshots available\"}", "no snapshots"};
        std::sort(metas.begin(), metas.end());
        auto latest = metas.back();
        std::ifstream ifs(latest);
        std::string existed_flag, target_str, bak_str;
        std::getline(ifs, existed_flag);
        std::getline(ifs, target_str);
        std::getline(ifs, bak_str);
        std::error_code ec;
        if (existed_flag == "1") {
            std::filesystem::copy_file(bak_str, target_str, std::filesystem::copy_options::overwrite_existing, ec);
            std::filesystem::remove(bak_str, ec);
        } else {
            std::filesystem::remove(target_str, ec);
        }
        std::filesystem::remove(latest, ec);
        return ToolOutput{true, "{\"ok\":true,\"restored\":\"" + json_escape(target_str) + "\"}", "ok"};
    }

    if (tool == "desktop_open_app") {
        std::string app = get_arg("app");
        static const std::vector<std::string> allowed = {"dolphin", "konsole", "firefox", "kate", "okular", "systemsettings"};
        if (std::find(allowed.begin(), allowed.end(), app) == allowed.end()) {
            return ToolOutput{false, "{\"ok\":false,\"error\":\"app not in allowlist\"}", "app not allowed"};
        }
        if (dry_run_) return ToolOutput{true, "{\"ok\":true,\"dry_run\":true,\"launched\":\"" + app + "\"}", "ok"};
        spawn_detached({app});
        return ToolOutput{true, "{\"ok\":true,\"launched\":\"" + app + "\"}", "ok"};
    }

    if (tool == "desktop_open_url") {
        std::string url = get_arg("url");
        if (url.rfind("https://", 0) != 0 && url.rfind("http://", 0) != 0) {
            return ToolOutput{false, "{\"ok\":false,\"error\":\"only http/https allowed\"}", "bad url"};
        }
        if (dry_run_) return ToolOutput{true, "{\"ok\":true,\"dry_run\":true,\"url\":\"" + json_escape(url) + "\"}", "ok"};
        spawn_detached({"xdg-open", url});
        return ToolOutput{true, "{\"ok\":true,\"url\":\"" + json_escape(url) + "\"}", "ok"};
    }

    if (tool == "desktop_set_wallpaper") {
        std::string wp = get_arg("path", "/usr/share/wallpapers/Inator/contents/images/2720x1530.png");
        if (dry_run_) return ToolOutput{true, "{\"ok\":true,\"dry_run\":true,\"wallpaper\":\"" + json_escape(wp) + "\"}", "ok"};
        auto r = run_argv({"plasma-apply-wallpaperimage", wp});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + "}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "desktop_notify") {
        std::string title = get_arg("title", "Inator Assistant").substr(0, 80);
        std::string body = get_arg("body").substr(0, 240);
        if (dry_run_) return ToolOutput{true, "{\"ok\":true,\"dry_run\":true}", "ok"};
        auto r = run_argv({"notify-send", title, body});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + "}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "desktop_screenshot") {
        auto out_path = resolve_user_path(get_arg("path", "~/assistant-workspace/screenshot.png"));
        if (out_path.has_parent_path()) std::filesystem::create_directories(out_path.parent_path());
        if (dry_run_) {
            return ToolOutput{true, "{\"ok\":true,\"dry_run\":true,\"path\":\"" + json_escape(out_path.string()) + "\"}", "ok"};
        }
        auto r = run_argv({"spectacle", "-b", "-n", "-o", out_path.string()});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + ",\"path\":\"" + json_escape(out_path.string()) + "\"}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "inv_install") {
        std::string pkg = get_arg("package");
        if (dry_run_) return ToolOutput{true, "{\"ok\":true,\"dry_run\":true,\"package\":\"" + json_escape(pkg) + "\"}", "ok"};
        auto r = run_argv({"inv", "install", pkg});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + "}", r.ok ? "ok" : r.stderr_text};
    }

    if (tool == "service_restart") {
        std::string unit = get_arg("unit");
        if (dry_run_) return ToolOutput{true, "{\"ok\":true,\"dry_run\":true,\"unit\":\"" + json_escape(unit) + "\"}", "ok"};
        auto r = run_argv({"systemctl", "restart", unit});
        return ToolOutput{r.ok, "{\"ok\":" + std::string(r.ok ? "true" : "false") + "}", r.ok ? "ok" : r.stderr_text};
    }

    return ToolOutput{false, "{\"ok\":false,\"error\":\"unimplemented tool\"}", "unimplemented"};
}

} // namespace inator
