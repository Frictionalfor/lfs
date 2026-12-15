#include "inator_ai.hpp"

#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QConicalGradient>
#include <QFormLayout>
#include <QHBoxLayout>
#include <QKeySequence>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMainWindow>
#include <QMessageBox>
#include <QPainter>
#include <QPen>
#include <QPushButton>
#include <QShortcut>
#include <QSplitter>
#include <QTabWidget>
#include <QTextEdit>
#include <QTimer>
#include <QVBoxLayout>
#include <QWidget>

#include <cstdlib>
#include <filesystem>

namespace {

class InatorRingWidget : public QWidget {
public:
    explicit InatorRingWidget(QWidget* parent = nullptr) : QWidget(parent) {
        setFixedSize(48, 48);
        auto* timer = new QTimer(this);
        connect(timer, &QTimer::timeout, this, [this]() {
            angle_ = (angle_ + 6) % 360;
            update();
        });
        timer->start(33);
    }

protected:
    void paintEvent(QPaintEvent*) override {
        QPainter p(this);
        p.setRenderHint(QPainter::Antialiasing, true);
        QRectF r(6, 6, width() - 12, height() - 12);
        QConicalGradient grad(r.center(), static_cast<qreal>(angle_));
        grad.setColorAt(0.0, QColor("#22d3ee"));
        grad.setColorAt(0.35, QColor("#818cf8"));
        grad.setColorAt(0.7, QColor("#c084fc"));
        grad.setColorAt(1.0, QColor("#22d3ee"));
        QPen pen(QBrush(grad), 4.0, Qt::SolidLine, Qt::RoundCap);
        p.setPen(pen);
        p.drawEllipse(r);

        p.setPen(Qt::NoPen);
        p.setBrush(QColor("#0d121d"));
        p.drawEllipse(r.adjusted(6, 6, -6, -6));
        p.setBrush(QColor("#22d3ee"));
        p.drawEllipse(r.center(), 4.0, 4.0);
    }

private:
    int angle_ = 0;
};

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
    return std::filesystem::current_path() / "assistant" / "policy";
}

} // namespace

int main(int argc, char** argv) {
    QApplication app(argc, argv);

    const auto state_dir = default_state_dir();
    const auto policy_dir = find_policy_dir();

    inator::PolicyEngine policy(policy_dir / "policy.toml", policy_dir / "privileged.toml", state_dir);
    inator::AuditLog audit(state_dir / "audit.jsonl");
    inator::ToolExecutor executor(state_dir);
    inator::SettingsStore store;

    QMainWindow win;
    win.setWindowTitle("Inator AI — Desktop & Agentic Mode (Super+A)");
    win.resize(560, 700);
    win.setStyleSheet(
        "QMainWindow, QWidget { background: #090c12; color: #e2e8f0; font-family: monospace; }"
        "QTabWidget::pane { border: 1px solid #232a3b; border-radius: 8px; }"
        "QTabBar::tab { background: #111827; color: #94a3b8; padding: 8px 16px; border-top-left-radius: 6px; border-top-right-radius: 6px; }"
        "QTabBar::tab:selected { background: #1e293b; color: #22d3ee; font-weight: bold; }"
        "QLineEdit, QComboBox { background: #111827; border: 1px solid #334155; border-radius: 6px; padding: 7px; color: #f8fafc; }"
        "QLineEdit:focus, QComboBox:focus { border-color: #38bdf8; }"
        "QPushButton { background: #1e293b; border: 1px solid #334155; border-radius: 6px; padding: 7px 14px; color: #e2e8f0; }"
        "QPushButton:hover { border-color: #38bdf8; }"
        "QTextEdit, QListWidget { background: #0d121d; border: 1px solid #232a3b; border-radius: 8px; padding: 6px; }");

    auto gui_confirm = [&](const std::string& tool, const std::unordered_map<std::string, std::string>&, const std::string& preview) {
        auto reply = QMessageBox::question(
            &win,
            "Inator Consent Required (Tier 2)",
            QString("Tool: %1\n\nExact command:\n%2\n\nAllow this privileged action?")
                .arg(QString::fromStdString(tool))
                .arg(QString::fromStdString(preview)),
            QMessageBox::Yes | QMessageBox::No,
            QMessageBox::No);
        return reply == QMessageBox::Yes;
    };

    inator::ToolBroker broker(policy, audit, executor, gui_confirm);
    inator::AgenticSession session(broker);

    auto* tabs = new QTabWidget(&win);
    win.setCentralWidget(tabs);

    // --- Tab 1: Assistant (Veda-inspired Desktop Mode <-> Agentic Mode) ---
    auto* agent_tab = new QWidget();
    auto* outer = new QVBoxLayout(agent_tab);

    auto* top_bar = new QHBoxLayout();
    auto* ring = new InatorRingWidget();
    auto* ring_label = new QLabel("INATOR AI  [Desktop Mode]");
    ring_label->setStyleSheet("color: #22d3ee; font-weight: bold; font-size: 14px;");
    auto* mode_btn = new QPushButton("Agentic Mode (Ctrl+Shift+A)");
    auto* clear_btn = new QPushButton("Clear");
    auto* kill_btn = new QPushButton("Kill Switch");
    kill_btn->setStyleSheet("background: #7f1d1d; border-color: #ef4444; color: #fecaca;");
    auto [audit_ok, audit_msg] = audit.verify_chain();
    auto* audit_lbl = new QLabel(audit_ok ? "Audit: OK" : "Audit: FAIL");
    audit_lbl->setStyleSheet(audit_ok ? "color: #34d399; font-size: 11px;" : "color: #ef4444; font-size: 11px;");
    audit_lbl->setToolTip(QString::fromStdString(audit_msg));
    top_bar->addWidget(ring);
    top_bar->addWidget(ring_label);
    top_bar->addWidget(audit_lbl);
    top_bar->addStretch();
    top_bar->addWidget(clear_btn);
    top_bar->addWidget(mode_btn);
    top_bar->addWidget(kill_btn);
    outer->addLayout(top_bar);

    auto* splitter = new QSplitter(Qt::Horizontal);
    auto* steps_list = new QListWidget();

    auto* stage_pane = new QWidget();
    auto* stage_layout = new QVBoxLayout(stage_pane);
    stage_layout->setContentsMargins(0, 0, 0, 0);
    auto* stage_box = new QTextEdit();
    stage_box->setReadOnly(true);
    stage_box->setPlainText("Ask Inator to check system health, open apps, inspect logs, or manage inv packages.");
    stage_layout->addWidget(stage_box, 1);

    // Veda-inspired App Shelf at the foot of the Stage
    auto* shelf_bar = new QHBoxLayout();
    for (const char* app_name : {"dolphin", "konsole", "firefox", "kate", "systemsettings"}) {
        auto* btn = new QPushButton(QString("Launch %1").arg(app_name));
        QObject::connect(btn, &QPushButton::clicked, [&, app_name]() {
            auto res = session.submit(std::string("open ") + app_name);
            const auto& last = session.steps().back();
            steps_list->addItem((last.status == "done" ? "✔ " : "✖ ") + QString::fromStdString(last.title));
            if (res) stage_box->setPlainText(QString::fromStdString(res->output.json_text));
        });
        shelf_bar->addWidget(btn);
    }
    stage_layout->addLayout(shelf_bar);
    stage_pane->hide();

    splitter->addWidget(steps_list);
    splitter->addWidget(stage_pane);
    outer->addWidget(splitter, 1);

    auto* input_bar = new QHBoxLayout();
    auto* prompt_input = new QLineEdit();
    prompt_input->setPlaceholderText("Ask Inator... (e.g. 'system info', 'open dolphin', 'inv doctor')");
    auto* run_btn = new QPushButton("Run");
    input_bar->addWidget(prompt_input, 1);
    input_bar->addWidget(run_btn);
    outer->addLayout(input_bar);

    auto toggle_mode = [&]() {
        std::string m = session.toggle_mode();
        if (m == "agentic") {
            ring_label->setText("INATOR AI  [Agentic Mode]");
            mode_btn->setText("Desktop Mode (Ctrl+Shift+A)");
            stage_pane->show();
            win.showFullScreen();
        } else {
            ring_label->setText("INATOR AI  [Desktop Mode]");
            mode_btn->setText("Agentic Mode (Ctrl+Shift+A)");
            stage_pane->hide();
            win.showNormal();
            win.resize(560, 700);
        }
    };
    QObject::connect(mode_btn, &QPushButton::clicked, toggle_mode);
    QObject::connect(clear_btn, &QPushButton::clicked, [&]() {
        steps_list->clear();
        stage_box->setPlainText("Stage cleared.");
    });
    auto* shortcut = new QShortcut(QKeySequence("Ctrl+Shift+A"), &win);
    QObject::connect(shortcut, &QShortcut::activated, toggle_mode);

    QObject::connect(kill_btn, &QPushButton::clicked, [&]() {
        if (policy.is_killed()) {
            policy.clear_kill_switch();
            kill_btn->setText("Kill Switch");
            steps_list->addItem("✔ Kill switch cleared");
        } else {
            policy.activate_kill_switch("GUI kill switch");
            kill_btn->setText("Unkill");
            steps_list->addItem("✖ KILL SWITCH ACTIVATED");
        }
    });

    auto submit_prompt = [&]() {
        QString qtext = prompt_input->text().trimmed();
        if (qtext.isEmpty()) return;
        prompt_input->clear();
        auto res = session.submit(qtext.toStdString());
        const auto& last = session.steps().back();
        QString icon = (last.status == "done") ? "✔" : "✖";
        steps_list->addItem(icon + " " + QString::fromStdString(last.title));
        if (res) {
            stage_box->setPlainText(QString::fromStdString(res->output.json_text));
        } else {
            stage_box->setPlainText("No matching typed tool for: " + qtext);
        }
    };
    QObject::connect(run_btn, &QPushButton::clicked, submit_prompt);
    QObject::connect(prompt_input, &QLineEdit::returnPressed, submit_prompt);

    tabs->addTab(agent_tab, "Assistant");

    // --- Tab 2: Settings (API Key, Backend, Model, Endpoint, Wake Word) ---
    auto* settings_tab = new QWidget();
    auto* slayout = new QVBoxLayout(settings_tab);
    auto* form = new QFormLayout();

    inator::AssistantSettings cur = store.load();
    auto* backend_cb = new QComboBox();
    backend_cb->addItems({"offline", "ollama", "openai", "anthropic"});
    backend_cb->setCurrentText(QString::fromStdString(cur.backend));

    auto* model_edit = new QLineEdit(QString::fromStdString(cur.model));
    auto* endpoint_edit = new QLineEdit(QString::fromStdString(cur.endpoint_url));
    auto* wake_edit = new QLineEdit(QString::fromStdString(cur.wake_word));

    auto* key_row = new QHBoxLayout();
    auto* key_edit = new QLineEdit(QString::fromStdString(cur.api_key));
    key_edit->setEchoMode(QLineEdit::Password);
    key_edit->setPlaceholderText("Stored 0600 in secrets.env (hidden from model tools)");
    auto* show_key_btn = new QPushButton("Show");
    show_key_btn->setCheckable(true);
    QObject::connect(show_key_btn, &QPushButton::toggled, [&](bool checked) {
        key_edit->setEchoMode(checked ? QLineEdit::Normal : QLineEdit::Password);
        show_key_btn->setText(checked ? "Hide" : "Show");
    });
    key_row->addWidget(key_edit, 1);
    key_row->addWidget(show_key_btn);

    auto* tts_cb = new QCheckBox("Enable voice TTS (espeak-ng)");
    tts_cb->setChecked(cur.voice_tts);

    form->addRow("AI Backend:", backend_cb);
    form->addRow("Model:", model_edit);
    form->addRow("Endpoint URL:", endpoint_edit);
    form->addRow("API Key:", key_row);
    form->addRow("Wake Word:", wake_edit);
    form->addRow("", tts_cb);
    slayout->addLayout(form);

    auto* save_btn = new QPushButton("Save Settings");
    save_btn->setStyleSheet("background: #0e7490; border-color: #22d3ee; color: #f8fafc; font-weight: bold;");
    auto* status_lbl = new QLabel(QString("Config: %1").arg(QString::fromStdString(store.config_path().string())));
    status_lbl->setStyleSheet("color: #94a3b8; font-size: 11px;");

    QObject::connect(save_btn, &QPushButton::clicked, [&]() {
        inator::AssistantSettings next;
        next.backend = backend_cb->currentText().toStdString();
        next.model = model_edit->text().trimmed().toStdString();
        next.endpoint_url = endpoint_edit->text().trimmed().toStdString();
        next.wake_word = wake_edit->text().trimmed().toStdString();
        next.voice_tts = tts_cb->isChecked();
        next.api_key = key_edit->text().toStdString();
        if (store.save(next)) {
            status_lbl->setText(
                QString("Saved! API key (%1) stored 0600 in %2")
                    .arg(QString::fromStdString(inator::SettingsStore::mask_secret(next.api_key)))
                    .arg(QString::fromStdString(store.secrets_path().string())));
        } else {
            status_lbl->setText("Error: failed to write settings.");
        }
    });

    slayout->addWidget(save_btn);
    slayout->addWidget(status_lbl);
    slayout->addStretch();

    tabs->addTab(settings_tab, "Settings");

    win.show();
    return app.exec();
}
