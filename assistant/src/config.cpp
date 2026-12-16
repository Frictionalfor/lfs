#include "inator_ai.hpp"

#include <cstdlib>
#include <fcntl.h>
#include <fstream>
#include <sys/stat.h>
#include <unistd.h>

namespace inator {

namespace {

std::filesystem::path default_config_dir() {
    if (const char* env = std::getenv("INATOR_AI_CONFIG_DIR")) return std::filesystem::path(env);
    if (const char* xdg = std::getenv("XDG_CONFIG_HOME")) return std::filesystem::path(xdg) / "inator-assistant";
    const char* home = std::getenv("HOME");
    return (home ? std::filesystem::path(home) : std::filesystem::current_path()) / ".config" / "inator-assistant";
}

} // namespace

SettingsStore::SettingsStore(std::filesystem::path config_dir)
    : config_dir_(config_dir.empty() ? default_config_dir() : std::move(config_dir)) {
    std::filesystem::create_directories(config_dir_);
    config_path_ = config_dir_ / "settings.conf";
    secrets_path_ = config_dir_ / "secrets.env";
}

std::string SettingsStore::mask_secret(const std::string& key) {
    if (key.empty()) return "(not set)";
    if (key.size() <= 8) return "********";
    return key.substr(0, 4) + "..." + key.substr(key.size() - 4);
}

AssistantSettings SettingsStore::load() const {
    AssistantSettings s;
    if (std::filesystem::exists(config_path_)) {
        std::ifstream ifs(config_path_);
        std::string line;
        while (std::getline(ifs, line)) {
            auto eq = line.find('=');
            if (eq == std::string::npos) continue;
            std::string k = line.substr(0, eq);
            std::string v = line.substr(eq + 1);
            if (k == "backend" && !v.empty()) s.backend = v;
            else if (k == "model" && !v.empty()) s.model = v;
            else if (k == "endpoint_url" && !v.empty()) s.endpoint_url = v;
            else if (k == "wake_word" && !v.empty()) s.wake_word = v;
            else if (k == "voice_tts") s.voice_tts = (v == "1" || v == "true");
        }
    }
    if (std::filesystem::exists(secrets_path_)) {
        std::ifstream ifs(secrets_path_);
        std::string line;
        while (std::getline(ifs, line)) {
            if (line.rfind("INATOR_AI_API_KEY=", 0) == 0) {
                s.api_key = line.substr(18);
            }
        }
    }
    return s;
}

bool SettingsStore::save(const AssistantSettings& s) const {
    if (s.backend != "offline" && s.backend != "ollama" && s.backend != "openai" && s.backend != "anthropic") {
        return false;
    }
    auto has_newline = [](const std::string& v) {
        return v.find('\n') != std::string::npos || v.find('\r') != std::string::npos;
    };
    if (has_newline(s.model) || has_newline(s.endpoint_url) || has_newline(s.wake_word) || has_newline(s.api_key)) {
        return false;
    }
    std::filesystem::create_directories(config_dir_);
    {
        std::ofstream ofs(config_path_, std::ios::trunc);
        if (!ofs) return false;
        ofs << "backend=" << s.backend << "\n"
            << "model=" << s.model << "\n"
            << "endpoint_url=" << s.endpoint_url << "\n"
            << "wake_word=" << s.wake_word << "\n"
            << "voice_tts=" << (s.voice_tts ? "true" : "false") << "\n";
    }

    // Write API key strictly with 0600 permissions so other users / model tools cannot read it
    int fd = ::open(secrets_path_.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return false;
    ::fchmod(fd, 0600);
    std::string data = "INATOR_AI_API_KEY=" + s.api_key + "\n";
    size_t written = 0;
    while (written < data.size()) {
        ssize_t n = ::write(fd, data.data() + written, data.size() - written);
        if (n <= 0) {
            ::close(fd);
            return false;
        }
        written += static_cast<size_t>(n);
    }
    ::fsync(fd);
    ::close(fd);
    return true;
}

} // namespace inator
