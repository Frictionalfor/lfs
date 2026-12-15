#include "inator_ai.hpp"

#include <cstdlib>
#include <iostream>
#include <unistd.h>

namespace {

std::filesystem::path default_state_dir() {
    if (const char* env = std::getenv("INATOR_AI_STATE_DIR")) return std::filesystem::path(env);
    const char* home = std::getenv("HOME");
    return (home ? std::filesystem::path(home) : std::filesystem::current_path()) / ".local" / "state" / "inator-assistant";
}

std::filesystem::path find_policy_dir() {
    if (const char* env = std::getenv("INATOR_AI_POLICY_DIR")) return std::filesystem::path(env);
    if (std::filesystem::exists("/etc/inator-assistant/policy/policy.toml")) {
        return "/etc/inator-assistant/policy";
    }
    if (std::filesystem::exists("policy/policy.toml")) {
        return "policy";
    }
    return std::filesystem::current_path() / "assistant" / "policy";
}

bool terminal_confirm(const std::string& tool, const std::unordered_map<std::string, std::string>&, const std::string& preview) {
    if (!::isatty(STDIN_FILENO)) return false;
    std::cout << "[Tier-2 CONFIRM] " << tool << ": `" << preview << "` — proceed? [y/N]: " << std::flush;
    std::string ans;
    if (!std::getline(std::cin, ans)) return false;
    return ans == "y" || ans == "Y" || ans == "yes" || ans == "YES";
}

} // namespace

int main(int argc, char** argv) {
    if (argc < 2) {
        std::cerr << "Usage: inator-ai [--dry-run] [--version|--help] <ask|chat|gui|settings|tools|run|status|kill|unkill|audit|voice> ...\n";
        return 2;
    }

    bool dry_run = false;
    int argi = 1;
    while (argi < argc) {
        std::string a = argv[argi];
        if (a == "--dry-run") {
            dry_run = true;
            ++argi;
        } else if (a == "--version" || a == "-V") {
            std::cout << "inator-ai 0.2.0 (C++20, OpenSSL SHA-256 audit)\n";
            return 0;
        } else if (a == "--help" || a == "-h") {
            std::cout << "inator-ai — Inator Policy-Gated AI Assistant\n"
                      << "Commands: ask, chat, gui, settings, tools, run, status, kill, unkill, audit, voice\n";
            return 0;
        } else {
            break;
        }
    }
    if (argi >= argc) return 2;

    const std::string cmd = argv[argi++];
    const auto state_dir = default_state_dir();
    const auto policy_dir = find_policy_dir();

    inator::PolicyEngine policy(policy_dir / "policy.toml", policy_dir / "privileged.toml", state_dir);
    inator::AuditLog audit(state_dir / "audit.jsonl");
    inator::ToolExecutor executor(state_dir, {}, dry_run);
    inator::ToolBroker broker(policy, audit, executor, terminal_confirm);

    if (cmd == "kill") {
        policy.activate_kill_switch("operator kill switch");
        std::cout << "KILL SWITCH ACTIVE: " << policy.freeze_path() << "\n";
        return 0;
    }
    if (cmd == "unkill") {
        policy.clear_kill_switch();
        std::cout << "Kill switch cleared.\n";
        return 0;
    }
    if (cmd == "tools") {
        std::cout << "{\"tier0\":[\"list_files\",\"read_file\",\"system_info\",\"service_status\",\"journal_tail\",\"inv_list\",\"inv_search\",\"inv_doctor\",\"desktop_window_list\"],"
                  << "\"tier1\":[\"write_workspace_file\",\"mkdir_workspace\",\"undo_last_edit\",\"desktop_open_app\",\"desktop_open_url\",\"desktop_set_wallpaper\",\"desktop_notify\",\"desktop_screenshot\"],"
                  << "\"tier2\":[\"inv_install\",\"service_restart\"],"
                  << "\"tier3\":[\"delete_system_path\",\"modify_policy\",\"modify_audit\"]}\n";
        return 0;
    }
    if (cmd == "status") {
        auto [ok, msg] = audit.verify_chain();
        inator::SettingsStore store;
        auto cfg = store.load();
        std::cout << "{\"killed\":" << (policy.is_killed() ? "true" : "false")
                  << ",\"audit_valid\":" << (ok ? "true" : "false")
                  << ",\"audit_count\":" << audit.count()
                  << ",\"audit_info\":\"" << inator::json_escape(msg) << "\""
                  << ",\"backend\":\"" << inator::json_escape(cfg.backend) << "\""
                  << ",\"model\":\"" << inator::json_escape(cfg.model) << "\"}\n";
        return ok ? 0 : 1;
    }
    if (cmd == "audit") {
        if (argi < argc && std::string(argv[argi]) == "verify") {
            auto [ok, msg] = audit.verify_chain();
            std::cout << (ok ? "PASS: " : "FAIL: ") << msg << "\n";
            return ok ? 0 : 1;
        }
        auto entries = audit.read_all();
        std::cout << "[\n";
        size_t start = entries.size() > 10 ? entries.size() - 10 : 0;
        for (size_t i = start; i < entries.size(); ++i) {
            if (i > start) std::cout << ",\n";
            std::cout << "  {\"ts\":\"" << entries[i].ts << "\",\"tool\":\"" << entries[i].tool
                      << "\",\"decision\":\"" << entries[i].decision << "\",\"status\":\"" << entries[i].status << "\"}";
        }
        std::cout << "\n]\n";
        return 0;
    }
    if (cmd == "run") {
        if (argi >= argc) {
            std::cerr << "Usage: inator-ai run <tool> [--args '{...}']\n";
            return 2;
        }
        std::string tool = argv[argi++];
        std::string args_json = "{}";
        if (argi + 1 < argc && std::string(argv[argi]) == "--args") args_json = argv[argi + 1];
        auto res = broker.call("run " + tool, "direct CLI invocation", tool, inator::parse_flat_json_obj(args_json));
        std::cout << "{\"ok\":" << (res.ok ? "true" : "false") << ",\"decision\":\"" << res.decision
                  << "\",\"tier\":" << res.tier << ",\"output\":" << res.output.json_text << "}\n";
        return res.ok ? 0 : 1;
    }
    if (cmd == "ask") {
        std::string prompt;
        for (int i = argi; i < argc; ++i) {
            if (!prompt.empty()) prompt += " ";
            prompt += argv[i];
        }
        auto proposed = inator::offline_route(prompt);
        if (!proposed) {
            std::cerr << "No matching typed tool for request.\n";
            return 1;
        }
        auto res = broker.call(prompt, proposed->reason, proposed->tool, proposed->args);
        std::cout << "{\"tool\":\"" << proposed->tool << "\",\"decision\":\"" << res.decision
                  << "\",\"tier\":" << res.tier << ",\"ok\":" << (res.ok ? "true" : "false")
                  << ",\"output\":" << res.output.json_text << "}\n";
        return res.ok ? 0 : 1;
    }
    if (cmd == "chat" || cmd == "voice") {
        const bool voice_mode = (cmd == "voice");
        inator::SettingsStore store;
        const std::string wake_word = store.load().wake_word;
        inator::AgenticSession session(broker);
        std::cout << (voice_mode ? ("Inator Voice Listener (wake word: '" + wake_word + "')\n")
                                 : "Inator AI Assistant C++20 (commands: /status, /mode, /kill, /unkill, /exit)\n");
        std::string line;
        while (true) {
            std::cout << (voice_mode ? "voice> " : "inator-ai> ") << std::flush;
            if (!std::getline(std::cin, line)) break;
            if (line == "/exit" || line == "/quit") break;
            if (line == "/mode") {
                std::cout << "Mode: " << session.toggle_mode() << "\n";
                continue;
            }
            if (line == "/kill") {
                policy.activate_kill_switch("chat /kill");
                std::cout << "KILL SWITCH ACTIVE\n";
                continue;
            }
            if (line == "/unkill") {
                policy.clear_kill_switch();
                std::cout << "Kill switch cleared.\n";
                continue;
            }
            if (line == "/status") {
                auto [ok, msg] = audit.verify_chain();
                std::cout << "{\"killed\":" << (policy.is_killed() ? "true" : "false")
                          << ",\"audit_valid\":" << (ok ? "true" : "false") << "}\n";
                continue;
            }
            std::string req = line;
            if (voice_mode) {
                auto stripped = inator::strip_wake_word(line, wake_word);
                if (!stripped) continue;
                req = *stripped;
            }
            auto res = session.submit(req);
            if (!res) {
                std::cout << "No matching typed tool.\n";
            } else {
                std::cout << res->output.json_text << "\n";
            }
        }
        return 0;
    }

    if (cmd == "gui") {
        if (std::filesystem::exists("/usr/bin/inator-ai-gui")) {
            char* const gui_argv[] = {const_cast<char*>("/usr/bin/inator-ai-gui"), nullptr};
            ::execv("/usr/bin/inator-ai-gui", gui_argv);
        }
        std::cerr << "Qt6 GUI binary (/usr/bin/inator-ai-gui) not built yet; opening terminal settings/chat.\n";
        return 2;
    }
    if (cmd == "settings") {
        inator::SettingsStore store;
        inator::AssistantSettings s = store.load();
        bool changed = false;
        bool show_only = false;
        for (int i = argi; i < argc; ++i) {
            std::string flag = argv[i];
            if (flag == "--show") show_only = true;
            else if (flag == "--set-backend" && i + 1 < argc) { s.backend = argv[++i]; changed = true; }
            else if (flag == "--set-model" && i + 1 < argc) { s.model = argv[++i]; changed = true; }
            else if (flag == "--set-endpoint" && i + 1 < argc) { s.endpoint_url = argv[++i]; changed = true; }
            else if (flag == "--set-wake-word" && i + 1 < argc) { s.wake_word = argv[++i]; changed = true; }
            else if (flag == "--set-api-key" && i + 1 < argc) { s.api_key = argv[++i]; changed = true; }
        }
        if (!changed && !show_only && ::isatty(STDIN_FILENO)) {
            auto ask_field = [](const std::string& label, const std::string& cur, bool secret = false) {
                std::cout << label << " [" << (secret ? inator::SettingsStore::mask_secret(cur) : cur) << "]: " << std::flush;
                std::string val;
                if (std::getline(std::cin, val) && !val.empty()) return val;
                return cur;
            };
            s.backend = ask_field("Backend (offline/ollama/openai/anthropic)", s.backend);
            s.model = ask_field("Model", s.model);
            s.endpoint_url = ask_field("Endpoint URL", s.endpoint_url);
            s.wake_word = ask_field("Wake word", s.wake_word);
            s.api_key = ask_field("API Key", s.api_key, true);
            changed = true;
        }
        if (changed && !store.save(s)) {
            std::cerr << "Failed to save settings.\n";
            return 1;
        }
        std::cout << "{\"backend\":\"" << inator::json_escape(s.backend)
                  << "\",\"model\":\"" << inator::json_escape(s.model)
                  << "\",\"endpoint_url\":\"" << inator::json_escape(s.endpoint_url)
                  << "\",\"wake_word\":\"" << inator::json_escape(s.wake_word)
                  << "\",\"api_key\":\"" << inator::json_escape(inator::SettingsStore::mask_secret(s.api_key))
                  << "\",\"config_path\":\"" << inator::json_escape(store.config_path().string()) << "\"}\n";
        return 0;
    }

    std::cerr << "Unknown command: " << cmd << "\n";
    return 2;
}
