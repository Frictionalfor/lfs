#include "inator_ai.hpp"

namespace inator {

ToolBroker::ToolBroker(PolicyEngine& policy, AuditLog& audit, ToolExecutor& executor, ConfirmFn confirm_fn)
    : policy_(policy), audit_(audit), executor_(executor), confirm_fn_(std::move(confirm_fn)) {}

BrokerResult ToolBroker::call(
    const std::string& request,
    const std::string& reason,
    const std::string& tool,
    const std::unordered_map<std::string, std::string>& args) {
    const std::string args_json = args_to_json(args);
    PolicyDecision dec = policy_.evaluate(tool, args);

    if (dec.decision == "deny") {
        AuditRecord rec = audit_.append(request, reason, tool, dec.tier, args_json, "deny", "blocked", dec.reason);
        return BrokerResult{
            false,
            "deny",
            dec.tier,
            dec.reason,
            ToolOutput{false, "{\"ok\":false,\"error\":\"" + json_escape(dec.reason) + "\"}", dec.reason},
            rec.entry_hash,
        };
    }

    if (dec.decision == "confirm") {
        const std::string preview = dec.command_preview.empty() ? (tool + " " + args_json) : dec.command_preview;
        bool approved = confirm_fn_ ? confirm_fn_(tool, args, preview) : false;
        if (!approved) {
            AuditRecord rec = audit_.append(
                request, reason, tool, dec.tier, args_json, "confirm_denied", "cancelled", "user declined: " + preview);
            return BrokerResult{
                false,
                "confirm_denied",
                dec.tier,
                "confirmation declined for: " + preview,
                ToolOutput{false, "{\"ok\":false,\"error\":\"user declined tier-2 action\"}", "declined"},
                rec.entry_hash,
            };
        }
    }

    ToolOutput out = executor_.execute(tool, args);
    std::string summary = out.ok ? "ok" : (out.summary.empty() ? "failed" : out.summary);
    if (summary.size() > 240) summary.resize(240);

    AuditRecord rec = audit_.append(
        request, reason, tool, dec.tier, args_json, dec.decision, out.ok ? "executed" : "error", summary);
    return BrokerResult{out.ok, dec.decision, dec.tier, dec.reason, out, rec.entry_hash};
}

} // namespace inator
