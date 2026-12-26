#!/usr/bin/python3
import os
import runpy
import sys
from PyQt5 import QtCore

dist_path = "/usr/lib/python3/dist-packages/"
if dist_path not in sys.path:
    sys.path.append(dist_path)

from opensnitch.service import UIService
from opensnitch.config import Config
from opensnitch.dialogs.prompt import PromptDialog

# 1. Impone a runtime impostazioni Fail-Closed in QSettings (sovrascrivendo eventuali vecchi settings.conf):
#    - default_action = 0 (ACTION_DENY_IDX -> DENY automatico allo scadere del countdown di 30s!)
#    - default_duration = 0 (once -> una sola connessione di default)
#    - default_target = 3 (destinazione IP esatta anziché 0 = intero eseguibile o 2 = intera porta 443!)
#    - default_popup_advanced_dstport = True (vincola di default anche alla porta di destinazione esatta)
#    - disable_popups = False (impedisce la disattivazione silenziosa dei popup)
cfg = Config.init()
cfg.setSettings(Config.DEFAULT_ACTION_KEY, Config.ACTION_DENY_IDX)
cfg.setSettings(Config.DEFAULT_DURATION_KEY, 0)
cfg.setSettings(Config.DEFAULT_TARGET_KEY, 3)
cfg.setSettings(Config.DEFAULT_POPUP_ADVANCED_DSTPORT, True)
cfg.setSettings(Config.DEFAULT_DISABLE_POPUPS, False)
if not cfg.hasKey(Config.DEFAULT_TIMEOUT_KEY):
    cfg.setSettings(Config.DEFAULT_TIMEOUT_KEY, 30)

# 2. Hardening anti-esfiltrazione dei popup interattivi:
#    Di default OpenSnitch preseleziona "from this executable" (idx 0 -> es. consente /usr/bin/python3 ovunque)
#    oppure, se il binario CLI nel container non ha un .desktop in opensnitch-ui, cade su idx 2 ("to port 443"
#    -> consente QUALSIASI server HTTPS al mondo!). Forziamo invece la preselezione sull'hostname esatto
#    (FIELD_DST_HOST) o, in assenza di nome DNS, sull'IP di destinazione esatto (FIELD_DST_IP).
def _safe_set_default_target(self, combo, con, app_name, app_args):
    idx = combo.findData(self.FIELD_DST_HOST)
    if idx != -1:
        combo.setCurrentIndex(idx)
        return
    idx = combo.findData(self.FIELD_DST_IP)
    if idx != -1:
        combo.setCurrentIndex(idx)
        return
    combo.setCurrentIndex(0)

PromptDialog._set_default_target = _safe_set_default_target

if os.environ.get("OPENSNITCH_SHOW_MAIN_WINDOW", "1") == "1":
    def _show_gui_immediately(self):
        gui = self._stats_dialog

        def __show():
            gui.show()
            gui.raise_()
            gui.activateWindow()

        QtCore.QTimer.singleShot(400, __show)

    UIService._show_gui_if_tray_not_available = _show_gui_immediately

sys.argv[0] = "/usr/bin/opensnitch-ui"
runpy.run_path("/usr/bin/opensnitch-ui", run_name="__main__")
