#pragma once

#include <cstdint>
#include <filesystem>
#include <functional>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace inator {

struct AuditRecord {
    std::string ts;
    std::string request;
    std::string reason;
    std::string tool;
    int tier = 3;
    std::string args_json;
    std::string decision;
    std::string status;
    std::string result_summary;
    std::string prev_hash;
    std::string entry_hash;
};

class AuditLog {
public:
    explicit AuditLog(std::filesystem::path log_path);

    AuditRecord append(
        const std::string& request,
        const std::string& reason,
        const std::string& tool,
        int tier,
        const std::string& args_json,
        const std::string& decision,
        const std::string& status,
        const std::string& result_summary);

    std::vector<AuditRecord> read_all() const;
    size_t count() const;
    std::pair<bool, std::string> verify_chain() const;
    const std::filesystem::path& path() const { return log_path_; }

private:
    std::filesystem::path log_path_;
    std::string last_hash() const;
};

struct PolicyDecision {
    std::string decision; // "allow", "confirm", "deny"
    int tier = 3;
    std::string reason;
    std::string command_preview;
};

class PolicyEngine {
public:
    PolicyEngine(
        const std::filesystem::path& policy_path,
        const std::filesystem::path& privileged_path,
        std::filesystem::path state_dir,
        std::filesystem::path home_dir = {},
        std::filesystem::path repo_root = {});

    bool is_killed() const;
    void activate_kill_switch(const std::string& reason = "manual kill switch") const;
    void clear_kill_switch() const;
    std::filesystem::path freeze_path() const;

    PolicyDecision evaluate(const std::string& tool, const std::unordered_map<std::string, std::string>& args);

private:
    std::filesystem::path state_dir_;
    std::filesystem::path home_dir_;
    std::filesystem::path repo_root_;
    std::string freeze_file_ = "kill.freeze";
    int tier2_burst_max_ = 3;
    int tier2_window_sec_ = 60;
    std::vector<int64_t> tier2_timestamps_;

    std::vector<std::string> read_roots_;
    std::vector<std::string> write_roots_;
    std::vector<std::string> denied_paths_;
    std::vector<std::string> protected_repo_paths_;
    std::vector<std::string> tier0_tools_;
    std::vector<std::string> tier1_tools_;
    std::vector<std::string> tier2_tools_;
    std::vector<std::string> tier3_tools_;
    std::vector<std::string> allowed_units_;

    std::filesystem::path expand_path(const std::string& raw) const;
    std::optional<int> tier_for_tool(const std::string& tool) const;
    std::optional<std::string> check_denied_path(const std::filesystem::path& target, bool allow_repo_read) const;
    std::pair<bool, std::string> validate_path(const std::string& raw, const std::string& mode) const;
};

struct ToolOutput {
    bool ok = false;
    std::string json_text;
    std::string summary;
};

class ToolExecutor {
public:
    ToolExecutor(std::filesystem::path state_dir, std::filesystem::path home_dir = {}, bool dry_run = false);
    ToolOutput execute(const std::string& tool, const std::unordered_map<std::string, std::string>& args);

private:
    std::filesystem::path state_dir_;
    std::filesystem::path snapshots_dir_;
    std::filesystem::path home_dir_;
    bool dry_run_ = false;

    std::filesystem::path resolve_user_path(const std::string& raw) const;
};

using ConfirmFn = std::function<bool(const std::string& tool, const std::unordered_map<std::string, std::string>& args, const std::string& preview)>;

struct BrokerResult {
    bool ok = false;
    std::string decision;
    int tier = 3;
    std::string reason;
    ToolOutput output;
    std::string audit_hash;
};

class ToolBroker {
public:
    ToolBroker(PolicyEngine& policy, AuditLog& audit, ToolExecutor& executor, ConfirmFn confirm_fn = nullptr);
    BrokerResult call(
        const std::string& request,
        const std::string& reason,
        const std::string& tool,
        const std::unordered_map<std::string, std::string>& args = {});

private:
    PolicyEngine& policy_;
    AuditLog& audit_;
    ToolExecutor& executor_;
    ConfirmFn confirm_fn_;
};

struct ProposedAction {
    std::string tool;
    std::unordered_map<std::string, std::string> args;
    std::string reason;
};

std::optional<ProposedAction> offline_route(const std::string& prompt);
std::optional<std::string> strip_wake_word(const std::string& transcript, const std::string& wake_word = "hey inator");

struct StepEntry {
    std::string title;
    std::string status; // "done", "denied"
    std::string detail;
};

class AgenticSession {
public:
    explicit AgenticSession(ToolBroker& broker);
    std::string toggle_mode();
    const std::string& mode() const { return mode_; }
    std::optional<BrokerResult> submit(const std::string& prompt);
    const std::vector<StepEntry>& steps() const { return steps_; }

private:
    ToolBroker& broker_;
    std::string mode_ = "desktop";
    std::vector<StepEntry> steps_;
};

std::string json_escape(const std::string& s);
std::string args_to_json(const std::unordered_map<std::string, std::string>& args);
std::unordered_map<std::string, std::string> parse_flat_json_obj(const std::string& text);

struct AssistantSettings {
    std::string backend = "offline"; // offline | ollama | openai | anthropic
    std::string model = "llama3.2";
    std::string endpoint_url = "http://127.0.0.1:11434";
    std::string wake_word = "hey inator";
    bool voice_tts = false;
    std::string api_key; // stored separately in 0600 secrets.env, never readable by model tools
};

class SettingsStore {
public:
    explicit SettingsStore(std::filesystem::path config_dir = {});

    AssistantSettings load() const;
    bool save(const AssistantSettings& s) const;
    const std::filesystem::path& config_path() const { return config_path_; }
    const std::filesystem::path& secrets_path() const { return secrets_path_; }
    static std::string mask_secret(const std::string& key);

private:
    std::filesystem::path config_dir_;
    std::filesystem::path config_path_;
    std::filesystem::path secrets_path_;
};

} // namespace inator
