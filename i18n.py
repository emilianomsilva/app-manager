"""Translation strings for the App Manager UI (Portuguese / English)."""

import os

from PySide6.QtCore import QLocale

STRINGS = {
    "pt": {
        "title": "Gerenciador de Apps",
        "col_name": "Nome",
        "col_type": "Tipo",
        "col_detail": "Detalhe",
        "col_source": "Origem",
        "filter_label": "Filtrar:",
        "filter_all": "Todos",
        "search_placeholder": "Buscar aplicativo...",
        "refresh": "Recarregar",
        "open": "Abrir",
        "rename": "Renomear",
        "update": "Atualizar",
        "remove": "Remover",
        "warn_title": "Aviso",
        "select_first": "Selecione um aplicativo na lista.",
        "rename_title": "Renomear Aplicativo",
        "rename_prompt": "Novo nome:",
        "err_title": "Erro",
        "not_found": "Arquivo não encontrado:\n{path}",
        "update_unavailable": "Ferramenta de atualização do AppImageLauncher não encontrada.",
        "confirm_title": "Confirmar remoção",
        "confirm_msg": "Excluir '{name}'?\n\nIsso removerá o AppImage e a integração do menu.",
        "confirm_manual": "Excluir '{name}'?\n\nIsso apagará permanentemente:\n{path}",
        "confirm_remove": "Remover '{name}' ({kind})?\n\nComando: {cmd}\n\nPode ser solicitada autenticação.",
        "remove_err": "Falha ao remover:\n{err}",
        "rename_err": "Falha ao renomear:\n{err}",
        "update_err": "Falha ao atualizar:\n{err}",
        "backend_missing": "Backend em Nim não encontrado.\n\nCompile com:\nnim c -d:release --threads:on -o:app-manager-core core/app_manager_core.nim",
        "open_unavailable": "Nenhum executável conhecido para '{name}'.",
        "open_failed": "Não foi possível abrir '{name}':\n{err}",
        "loading": "Carregando aplicativos...",
        "count": "{n} aplicativo(s)",
        "update_started": "Atualização iniciada para '{name}'.",
        "copy_path": "Copiar path",
        "unnamed": "(Sem nome)",
        "type_apt": "APT",
        "type_snap": "SNAP",
        "type_flatpak": "FLATPAK",
        "type_appimage": "APPIMAGE",
        "type_manual": "MANUAL",
    },
    "en": {
        "title": "App Manager",
        "col_name": "Name",
        "col_type": "Type",
        "col_detail": "Detail",
        "col_source": "Source",
        "filter_label": "Filter:",
        "filter_all": "All",
        "search_placeholder": "Search applications...",
        "refresh": "Refresh",
        "open": "Open",
        "rename": "Rename",
        "update": "Update",
        "remove": "Remove",
        "warn_title": "Notice",
        "select_first": "Select an application from the list.",
        "rename_title": "Rename Application",
        "rename_prompt": "New name:",
        "err_title": "Error",
        "not_found": "File not found:\n{path}",
        "update_unavailable": "AppImageLauncher update tool not found.",
        "confirm_title": "Confirm removal",
        "confirm_msg": "Delete '{name}'?\n\nThis will remove the AppImage and its menu entry.",
        "confirm_manual": "Delete '{name}'?\n\nThis will permanently erase:\n{path}",
        "confirm_remove": "Remove '{name}' ({kind})?\n\nCommand: {cmd}\n\nAuthentication may be required.",
        "remove_err": "Failed to remove:\n{err}",
        "rename_err": "Failed to rename:\n{err}",
        "update_err": "Failed to update:\n{err}",
        "backend_missing": "Nim backend not found.\n\nBuild it with:\nnim c -d:release --threads:on -o:app-manager-core core/app_manager_core.nim",
        "open_unavailable": "No known executable for '{name}'.",
        "open_failed": "Could not open '{name}':\n{err}",
        "loading": "Loading applications...",
        "count": "{n} application(s)",
        "update_started": "Update started for '{name}'.",
        "copy_path": "Copy path",
        "unnamed": "(Unnamed)",
        "type_apt": "APT",
        "type_snap": "SNAP",
        "type_flatpak": "FLATPAK",
        "type_appimage": "APPIMAGE",
        "type_manual": "MANUAL",
    },
}


def get_lang() -> str:
    """Detect the UI language from the environment or the system locale."""
    loc = (
        os.environ.get("LC_ALL")
        or os.environ.get("LC_MESSAGES")
        or os.environ.get("LANGUAGE")
        or os.environ.get("LANG")
        or QLocale.system().name()
    ).lower()
    return "pt" if loc.startswith("pt") else "en"


def tr(key: str, **kwargs) -> str:
    """Translate a key and optionally format it with keyword arguments."""
    lang = get_lang()
    text = STRINGS[lang].get(key, STRINGS["en"][key])
    return text.format(**kwargs) if kwargs else text
