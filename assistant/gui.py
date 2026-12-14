"""Veda-inspired Desktop Mode + Agentic Mode (Super+A) shell for Inator AI Assistant."""

from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from typing import Any

from assistant.broker import BrokerResult, ToolBroker
from assistant.model import propose_action


@dataclass
class StepEntry:
    """Single ticked step shown in the Agentic Mode timeline."""

    title: str
    status: str  # "done", "denied", "pending"
    detail: str = ""


@dataclass
class AgenticSession:
    """Headless-testable state machine for Desktop Mode <-> Agentic Mode."""

    broker: ToolBroker
    mode: str = "desktop"  # "desktop" or "agentic"
    steps: list[StepEntry] = field(default_factory=list)
    stage_title: str = "Inator Stage"
    stage_content: str = "Ask Inator to inspect system health, launch apps, manage inv packages, or edit ~/assistant-workspace."

    def toggle_mode(self) -> str:
        self.mode = "agentic" if self.mode == "desktop" else "desktop"
        return self.mode

    def submit(self, prompt: str) -> BrokerResult | None:
        proposed, backend = propose_action(prompt)
        if proposed is None:
            self.steps.append(StepEntry(title=prompt, status="denied", detail=f"[{backend}] no matching typed tool"))
            return None

        res = self.broker.call(
            request=prompt,
            reason=proposed.reason,
            tool=proposed.tool,
            args=proposed.args,
        )
        status = "done" if res.ok else "denied"
        self.steps.append(StepEntry(title=f"{proposed.tool} ({proposed.reason})", status=status, detail=res.reason))
        self.stage_title = f"Stage: {proposed.tool} [{res.decision}]"
        self.stage_content = json.dumps(res.output, indent=2)
        return res


def launch_gui(broker_factory: Any) -> int:
    """Launch the Qt 6 Desktop/Agentic Mode UI (supports PySide6 or PyQt6)."""
    qt_mod = None
    try:
        from PySide6 import QtCore, QtGui, QtWidgets  # type: ignore
        qt_mod = ("PySide6", QtCore, QtGui, QtWidgets)
    except ImportError:
        try:
            from PyQt6 import QtCore, QtGui, QtWidgets  # type: ignore
            qt_mod = ("PyQt6", QtCore, QtGui, QtWidgets)
        except ImportError:
            print("GUI requires PySide6 or PyQt6. Falling back to 'inator-ai chat' in terminal.")
            return 2

    _, QtCore, QtGui, QtWidgets = qt_mod
    os.environ.setdefault("QT_QPA_PLATFORM", "wayland;xcb")
    app = QtWidgets.QApplication([])

    class InatorShell(QtWidgets.QMainWindow):
        def __init__(self) -> None:
            super().__init__()
            self.setWindowTitle("Inator Assistant — Desktop / Agentic Mode (Super+A)")
            self.resize(480, 660)
            self._pending_confirm = False

            def gui_confirm(tool: str, _args: dict[str, Any], preview: str) -> bool:
                reply = QtWidgets.QMessageBox.question(
                    self,
                    "Inator Consent Required (Tier 2)",
                    f"Tool: {tool}\n\nExact command:\n{preview}\n\nAllow this privileged action?",
                    QtWidgets.QMessageBox.StandardButton.Yes | QtWidgets.QMessageBox.StandardButton.No,
                    QtWidgets.QMessageBox.StandardButton.No,
                )
                return reply == QtWidgets.QMessageBox.StandardButton.Yes

            self.broker = broker_factory(confirm_fn=gui_confirm)
            self.session = AgenticSession(broker=self.broker)

            root = QtWidgets.QWidget()
            self.setCentralWidget(root)
            root.setStyleSheet(
                "QWidget { background: #090c12; color: #e2e8f0; font-family: monospace; }"
                "QLineEdit { background: #111827; border: 1px solid #38bdf8; border-radius: 8px; padding: 8px; }"
                "QPushButton { background: #1e293b; border: 1px solid #334155; border-radius: 6px; padding: 6px 12px; }"
                "QPushButton:hover { border-color: #38bdf8; }"
                "QTextEdit, QListWidget { background: #0d121d; border: 1px solid #232a3b; border-radius: 8px; }"
            )

            outer = QtWidgets.QVBoxLayout(root)
            top = QtWidgets.QHBoxLayout()
            self.ring_label = QtWidgets.QLabel("◉ INATOR AI  [Desktop Mode]")
            self.ring_label.setStyleSheet("color: #22d3ee; font-weight: bold; font-size: 14px;")
            self.mode_btn = QtWidgets.QPushButton("Agentic Mode (Ctrl+Shift+A)")
            self.mode_btn.clicked.connect(self.on_toggle_mode)
            self.kill_btn = QtWidgets.QPushButton("Kill Switch")
            self.kill_btn.setStyleSheet("background: #7f1d1d; border-color: #ef4444; color: #fecaca;")
            self.kill_btn.clicked.connect(self.on_kill)
            top.addWidget(self.ring_label)
            top.addStretch()
            top.addWidget(self.mode_btn)
            top.addWidget(self.kill_btn)
            outer.addLayout(top)

            self.splitter = QtWidgets.QSplitter(QtCore.Qt.Orientation.Horizontal)
            self.steps_list = QtWidgets.QListWidget()
            self.stage_box = QtWidgets.QTextEdit()
            self.stage_box.setReadOnly(True)
            self.stage_box.setPlainText(self.session.stage_content)
            self.splitter.addWidget(self.steps_list)
            self.splitter.addWidget(self.stage_box)
            self.stage_box.hide()
            outer.addWidget(self.splitter, 1)

            bottom = QtWidgets.QHBoxLayout()
            self.input = QtWidgets.QLineEdit()
            self.input.setPlaceholderText("Ask Inator... (e.g. 'system info', 'open dolphin', 'inv doctor')")
            self.input.returnPressed.connect(self.on_submit)
            send_btn = QtWidgets.QPushButton("Run")
            send_btn.clicked.connect(self.on_submit)
            bottom.addWidget(self.input, 1)
            bottom.addWidget(send_btn)
            outer.addLayout(bottom)

            shortcut = QtGui.QShortcut(QtGui.QKeySequence("Ctrl+Shift+A"), self)
            shortcut.activated.connect(self.on_toggle_mode)

        def on_toggle_mode(self) -> None:
            mode = self.session.toggle_mode()
            if mode == "agentic":
                self.ring_label.setText("◉ INATOR AI  [Agentic Mode]")
                self.mode_btn.setText("Desktop Mode (Ctrl+Shift+A)")
                self.stage_box.show()
                self.showFullScreen()
            else:
                self.ring_label.setText("◉ INATOR AI  [Desktop Mode]")
                self.mode_btn.setText("Agentic Mode (Ctrl+Shift+A)")
                self.stage_box.hide()
                self.showNormal()
                self.resize(480, 660)

        def on_kill(self) -> None:
            self.broker.policy.activate_kill_switch("GUI kill switch")
            self.steps_list.addItem("✖ KILL SWITCH ACTIVATED")

        def on_submit(self) -> None:
            text = self.input.text().strip()
            if not text:
                return
            self.input.clear()
            self.session.submit(text)
            latest = self.session.steps[-1]
            icon = "✔" if latest.status == "done" else "✖"
            self.steps_list.addItem(f"{icon} {latest.title}")
            self.stage_box.setPlainText(f"# {self.session.stage_title}\n\n{self.session.stage_content}")

    win = InatorShell()
    win.show()
    return app.exec()
