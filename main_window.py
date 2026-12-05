"""Main window: table, filters, search, and action buttons."""

import queue
import threading

from PySide6.QtCore import Qt, QTimer, QSettings
from PySide6.QtWidgets import (
    QComboBox,
    QHBoxLayout,
    QHeaderView,
    QLabel,
    QLineEdit,
    QMainWindow,
    QMessageBox,
    QPushButton,
    QTableWidget,
    QTableWidgetItem,
    QVBoxLayout,
    QWidget,
)

import collectors
from actions import open_app, remove_app, rename_appimage, update_appimage
from i18n import tr


class MainWindow(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle(tr("title"))
        self.resize(980, 560)

        self.apps: list[collectors.App] = []
        self._loading = False
        self._queue = queue.Queue()
        self._timer = QTimer(self)
        self._timer.timeout.connect(self._check_loader)

        central = QWidget()
        self.setCentralWidget(central)
        layout = QVBoxLayout(central)

        # Filter and search
        top = QHBoxLayout()
        top.addWidget(QLabel(tr("filter_label")))
        self.combo = QComboBox()
        self.combo.addItem(tr("filter_all"), "all")
        for kind in collectors.KINDS:
            self.combo.addItem(tr(f"type_{kind}"), kind)
        settings = QSettings("app-manager", "app-manager")
        saved_kind = settings.value("filter/kind", "all")
        saved_index = self.combo.findData(saved_kind)
        self.combo.setCurrentIndex(saved_index if saved_index >= 0 else 0)
        self.combo.currentIndexChanged.connect(lambda _: self.apply_filter())
        self.combo.currentIndexChanged.connect(
            lambda _: settings.setValue("filter/kind", self.combo.currentData())
        )
        top.addWidget(self.combo)
        self.search = QLineEdit()
        self.search.setPlaceholderText(tr("search_placeholder"))
        self.search.textChanged.connect(lambda _: self.apply_filter())
        top.addWidget(self.search, 1)
        layout.addLayout(top)

        # Applications table
        self.table = QTableWidget(0, 4)
        self.table.setHorizontalHeaderLabels([
            tr("col_name"), tr("col_type"), tr("col_detail"), tr("col_source")
        ])
        self.table.setSelectionBehavior(QTableWidget.SelectRows)
        self.table.setSelectionMode(QTableWidget.SingleSelection)
        self.table.setEditTriggers(QTableWidget.NoEditTriggers)
        header = self.table.horizontalHeader()
        header.setSectionResizeMode(0, QHeaderView.ResizeToContents)
        header.setSectionResizeMode(1, QHeaderView.ResizeToContents)
        header.setSectionResizeMode(2, QHeaderView.ResizeToContents)
        header.setSectionResizeMode(3, QHeaderView.Stretch)
        self.table.itemSelectionChanged.connect(self.update_buttons)
        self.table.doubleClicked.connect(lambda _: self.on_open())
        layout.addWidget(self.table)

        # Action buttons
        btn_layout = QHBoxLayout()
        self.btn_refresh = QPushButton(tr("refresh"))
        self.btn_refresh.clicked.connect(self.load_apps)
        btn_layout.addWidget(self.btn_refresh)
        btn_layout.addStretch()

        self.btn_open = QPushButton(tr("open"))
        self.btn_open.clicked.connect(self.on_open)
        btn_layout.addWidget(self.btn_open)

        self.btn_rename = QPushButton(tr("rename"))
        self.btn_rename.clicked.connect(self.on_rename)
        btn_layout.addWidget(self.btn_rename)

        self.btn_update = QPushButton(tr("update"))
        self.btn_update.clicked.connect(self.on_update)
        btn_layout.addWidget(self.btn_update)

        self.btn_remove = QPushButton(tr("remove"))
        self.btn_remove.clicked.connect(self.on_remove)
        btn_layout.addWidget(self.btn_remove)
        layout.addLayout(btn_layout)

        self.load_apps()

    # ------------------------------------------------------------------
    # Loading
    # ------------------------------------------------------------------

    def load_apps(self):
        self._loading = True
        self.update_buttons()
        self.statusBar().showMessage(tr("loading"))
        # A plain Python thread is used here: subprocess.run inside QThread
        # hangs on this system, so results are polled with a QTimer.
        threading.Thread(target=self._collect, daemon=True).start()
        self._timer.start(100)

    def _collect(self):
        try:
            self._queue.put(collectors.collect_apps())
        except Exception:
            self._queue.put([])

    def _check_loader(self):
        try:
            apps = self._queue.get_nowait()
        except queue.Empty:
            return
        self._timer.stop()
        self.on_loaded(apps)

    def on_loaded(self, apps):
        self.apps = apps
        self._loading = False
        self.apply_filter()

    def apply_filter(self):
        kind = self.combo.currentData()
        text = self.search.text().strip().lower()

        self.table.setSortingEnabled(False)
        self.table.setRowCount(0)
        shown = 0
        for app in self.apps:
            if kind != "all" and app.kind != kind:
                continue
            haystack = " ".join((app.name, app.kind, app.detail, app.source, app.path)).lower()
            if text and text not in haystack:
                continue
            row = self.table.rowCount()
            self.table.insertRow(row)
            item_name = QTableWidgetItem(app.name or tr("unnamed"))
            item_name.setData(Qt.UserRole, app)
            self.table.setItem(row, 0, item_name)
            self.table.setItem(row, 1, QTableWidgetItem(tr(f"type_{app.kind}")))
            self.table.setItem(row, 2, QTableWidgetItem(app.detail or "-"))
            self.table.setItem(row, 3, QTableWidgetItem(app.source or ""))
            shown += 1
        self.table.setSortingEnabled(True)
        self.table.sortItems(0, Qt.AscendingOrder)
        self.statusBar().showMessage(tr("count", n=shown))
        self.update_buttons()

    # ------------------------------------------------------------------
    # Selection
    # ------------------------------------------------------------------

    def get_selected(self, silent=False):
        row = self.table.currentRow()
        if row < 0:
            if not silent:
                QMessageBox.information(self, tr("warn_title"), tr("select_first"))
            return None
        item = self.table.item(row, 0)
        return item.data(Qt.UserRole) if item else None

    def update_buttons(self):
        app = self.get_selected(silent=True)
        has_app = app is not None
        self.btn_refresh.setEnabled(not self._loading)
        self.btn_open.setEnabled(has_app and not self._loading)
        self.btn_rename.setEnabled(
            has_app and app.kind == "appimage" and bool(app.desktop) and not self._loading
        )
        self.btn_update.setEnabled(has_app and app.kind == "appimage" and not self._loading)
        self.btn_remove.setEnabled(has_app and not self._loading)

    # ------------------------------------------------------------------
    # Actions
    # ------------------------------------------------------------------

    def on_open(self):
        app = self.get_selected()
        if app:
            open_app(app, self)

    def on_rename(self):
        app = self.get_selected()
        if app and rename_appimage(app, self):
            self.load_apps()

    def on_update(self):
        app = self.get_selected()
        if app and update_appimage(app, self):
            self.statusBar().showMessage(tr("update_started", name=app.name))

    def on_remove(self):
        app = self.get_selected()
        if app and remove_app(app, self):
            self.load_apps()
