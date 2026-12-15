#include "inator_ai.hpp"

#include <algorithm>
#include <cctype>
#include <ctime>
#include <fcntl.h>
#include <fstream>
#include <iomanip>
#include <openssl/evp.h>
#include <sstream>
#include <unistd.h>

namespace inator {

namespace {

std::string sha256_hex(const std::string& input) {
    unsigned char hash[EVP_MAX_MD_SIZE];
    unsigned int len = 0;
    EVP_MD_CTX* ctx = EVP_MD_CTX_new();
    if (!ctx) return {};
    EVP_DigestInit_ex(ctx, EVP_sha256(), nullptr);
    EVP_DigestUpdate(ctx, input.data(), input.size());
    EVP_DigestFinal_ex(ctx, hash, &len);
    EVP_MD_CTX_free(ctx);

    std::ostringstream oss;
    for (unsigned int i = 0; i < len; ++i) {
        oss << std::hex << std::setw(2) << std::setfill('0') << static_cast<int>(hash[i]);
    }
    return oss.str();
}

std::string utc_now_iso() {
    std::time_t now = std::time(nullptr);
    std::tm tm_utc{};
    gmtime_r(&now, &tm_utc);
    char buf[32];
    std::strftime(buf, sizeof(buf), "%Y-%m-%dT%H:%M:%SZ", &tm_utc);
    return std::string(buf);
}

std::string canonical_payload(const AuditRecord& r) {
    std::ostringstream oss;
    oss << "{\"args_json\":\"" << json_escape(r.args_json) << "\""
        << ",\"decision\":\"" << json_escape(r.decision) << "\""
        << ",\"prev_hash\":\"" << json_escape(r.prev_hash) << "\""
        << ",\"reason\":\"" << json_escape(r.reason) << "\""
        << ",\"request\":\"" << json_escape(r.request) << "\""
        << ",\"result_summary\":\"" << json_escape(r.result_summary) << "\""
        << ",\"status\":\"" << json_escape(r.status) << "\""
        << ",\"tier\":" << r.tier
        << ",\"tool\":\"" << json_escape(r.tool) << "\""
        << ",\"ts\":\"" << json_escape(r.ts) << "\"}";
    return oss.str();
}

std::optional<std::string> extract_json_str(const std::string& line, const std::string& key) {
    const std::string needle = "\"" + key + "\":\"";
    auto pos = line.find(needle);
    if (pos == std::string::npos) return std::nullopt;
    pos += needle.size();
    std::string out;
    bool esc = false;
    for (size_t i = pos; i < line.size(); ++i) {
        char c = line[i];
        if (esc) {
            if (c == 'n') out.push_back('\n');
            else if (c == 'r') out.push_back('\r');
            else if (c == 't') out.push_back('\t');
            else out.push_back(c);
            esc = false;
        } else if (c == '\\') {
            esc = true;
        } else if (c == '"') {
            return out;
        } else {
            out.push_back(c);
        }
    }
    return std::nullopt;
}

std::optional<int> extract_json_int(const std::string& line, const std::string& key) {
    const std::string needle = "\"" + key + "\":";
    auto pos = line.find(needle);
    if (pos == std::string::npos) return std::nullopt;
    pos += needle.size();
    while (pos < line.size() && std::isspace(static_cast<unsigned char>(line[pos]))) ++pos;
    size_t end = pos;
    while (end < line.size() && (std::isdigit(static_cast<unsigned char>(line[end])) || line[end] == '-')) ++end;
    if (end == pos) return std::nullopt;
    return std::stoi(line.substr(pos, end - pos));
}

} // namespace

std::string json_escape(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
        case '"': out += "\\\""; break;
        case '\\': out += "\\\\"; break;
        case '\n': out += "\\n"; break;
        case '\r': out += "\\r"; break;
        case '\t': out += "\\t"; break;
        default:
            if (c < 0x20) {
                char buf[8];
                std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                out += buf;
            } else {
                out.push_back(static_cast<char>(c));
            }
        }
    }
    return out;
}

std::string args_to_json(const std::unordered_map<std::string, std::string>& args) {
    std::vector<std::string> keys;
    keys.reserve(args.size());
    for (const auto& [k, _] : args) keys.push_back(k);
    std::sort(keys.begin(), keys.end());
    std::string out = "{";
    for (size_t i = 0; i < keys.size(); ++i) {
        if (i > 0) out += ",";
        out += "\"" + json_escape(keys[i]) + "\":\"" + json_escape(args.at(keys[i])) + "\"";
    }
    out += "}";
    return out;
}

std::unordered_map<std::string, std::string> parse_flat_json_obj(const std::string& text) {
    std::unordered_map<std::string, std::string> res;
    size_t i = 0;
    auto skip_ws = [&]() {
        while (i < text.size() && std::isspace(static_cast<unsigned char>(text[i]))) ++i;
    };
    auto parse_str = [&]() -> std::optional<std::string> {
        skip_ws();
        if (i >= text.size() || text[i] != '"') return std::nullopt;
        ++i;
        std::string s;
        bool esc = false;
        while (i < text.size()) {
            char c = text[i++];
            if (esc) {
                if (c == 'n') s.push_back('\n');
                else if (c == 't') s.push_back('\t');
                else s.push_back(c);
                esc = false;
            } else if (c == '\\') {
                esc = true;
            } else if (c == '"') {
                return s;
            } else {
                s.push_back(c);
            }
        }
        return std::nullopt;
    };
    skip_ws();
    if (i >= text.size() || text[i] != '{') return res;
    ++i;
    while (i < text.size()) {
        skip_ws();
        if (i < text.size() && text[i] == '}') break;
        auto k = parse_str();
        if (!k) break;
        skip_ws();
        if (i >= text.size() || text[i] != ':') break;
        ++i;
        auto v = parse_str();
        if (!v) break;
        res[*k] = *v;
        skip_ws();
        if (i < text.size() && text[i] == ',') ++i;
    }
    return res;
}

AuditLog::AuditLog(std::filesystem::path log_path) : log_path_(std::move(log_path)) {
    if (log_path_.has_parent_path()) {
        std::filesystem::create_directories(log_path_.parent_path());
    }
}

std::string AuditLog::last_hash() const {
    if (!std::filesystem::exists(log_path_)) return std::string(64, '0');
    std::ifstream ifs(log_path_);
    std::string line, last;
    while (std::getline(ifs, line)) {
        if (!line.empty()) last = line;
    }
    if (last.empty()) return std::string(64, '0');
    return extract_json_str(last, "entry_hash").value_or(std::string(64, '0'));
}

AuditRecord AuditLog::append(
    const std::string& request,
    const std::string& reason,
    const std::string& tool,
    int tier,
    const std::string& args_json,
    const std::string& decision,
    const std::string& status,
    const std::string& result_summary) {
    AuditRecord rec;
    rec.ts = utc_now_iso();
    rec.request = request;
    rec.reason = reason;
    rec.tool = tool;
    rec.tier = tier;
    rec.args_json = args_json;
    rec.decision = decision;
    rec.status = status;
    rec.result_summary = result_summary;
    rec.prev_hash = last_hash();
    rec.entry_hash = sha256_hex(canonical_payload(rec));

    std::string line = canonical_payload(rec);
    line.pop_back(); // remove trailing '}'
    line += ",\"entry_hash\":\"" + rec.entry_hash + "\"}\n";

    int fd = ::open(log_path_.c_str(), O_WRONLY | O_CREAT | O_APPEND, 0640);
    if (fd >= 0) {
        size_t written = 0;
        while (written < line.size()) {
            ssize_t n = ::write(fd, line.data() + written, line.size() - written);
            if (n <= 0) break;
            written += static_cast<size_t>(n);
        }
        ::fsync(fd);
        ::close(fd);
    }
    return rec;
}

std::vector<AuditRecord> AuditLog::read_all() const {
    std::vector<AuditRecord> out;
    if (!std::filesystem::exists(log_path_)) return out;
    std::ifstream ifs(log_path_);
    std::string line;
    while (std::getline(ifs, line)) {
        if (line.empty()) continue;
        AuditRecord r;
        r.ts = extract_json_str(line, "ts").value_or("");
        r.request = extract_json_str(line, "request").value_or("");
        r.reason = extract_json_str(line, "reason").value_or("");
        r.tool = extract_json_str(line, "tool").value_or("");
        r.tier = extract_json_int(line, "tier").value_or(3);
        r.args_json = extract_json_str(line, "args_json").value_or("{}");
        r.decision = extract_json_str(line, "decision").value_or("");
        r.status = extract_json_str(line, "status").value_or("");
        r.result_summary = extract_json_str(line, "result_summary").value_or("");
        r.prev_hash = extract_json_str(line, "prev_hash").value_or("");
        r.entry_hash = extract_json_str(line, "entry_hash").value_or("");
        out.push_back(std::move(r));
    }
    return out;
}

size_t AuditLog::count() const {
    return read_all().size();
}

std::pair<bool, std::string> AuditLog::verify_chain() const {
    if (!std::filesystem::exists(log_path_)) return {true, "empty audit log"};
    std::ifstream ifs(log_path_);
    std::string line;
    std::string expected_prev(64, '0');
    int count = 0;
    int idx = 0;
    while (std::getline(ifs, line)) {
        ++idx;
        if (line.empty()) continue;
        auto prev = extract_json_str(line, "prev_hash");
        auto hash = extract_json_str(line, "entry_hash");
        auto tier = extract_json_int(line, "tier");
        if (!prev || !hash || !tier) {
            return {false, "line " + std::to_string(idx) + ": malformed JSON record"};
        }
        if (*prev != expected_prev) {
            return {false, "line " + std::to_string(idx) + ": prev_hash mismatch"};
        }
        AuditRecord r;
        r.ts = extract_json_str(line, "ts").value_or("");
        r.request = extract_json_str(line, "request").value_or("");
        r.reason = extract_json_str(line, "reason").value_or("");
        r.tool = extract_json_str(line, "tool").value_or("");
        r.tier = *tier;
        r.args_json = extract_json_str(line, "args_json").value_or("{}");
        r.decision = extract_json_str(line, "decision").value_or("");
        r.status = extract_json_str(line, "status").value_or("");
        r.result_summary = extract_json_str(line, "result_summary").value_or("");
        r.prev_hash = *prev;
        if (sha256_hex(canonical_payload(r)) != *hash) {
            return {false, "line " + std::to_string(idx) + ": entry_hash tampered"};
        }
        expected_prev = *hash;
        ++count;
    }
    return {true, "verified " + std::to_string(count) + " entries"};
}

} // namespace inator
