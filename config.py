import getpass
import subprocess


def _get_keychain(service):
    result = subprocess.run(
        ["security", "find-generic-password", "-s", service, "-w"],
        capture_output=True, text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(
            f"Keychain entry '{service}' not found. "
            f"Run: security add-generic-password -a {getpass.getuser()} -s '{service}' -w 'your-secret'"
        )
    return result.stdout.strip()


def get_notion_api_key():
    return _get_keychain("TimeCollectionLogger_NotionKey")


def get_notion_database_id():
    return _get_keychain("TimeCollectionLogger_NotionDB")


def get_notion_inbox_database_id():
    """Inbox DB 用于存放待分类的独特活动（每种活动只出现一次）。
    如果未配置，则禁用收件箱功能（不影响主记录）。"""
    try:
        return _get_keychain("TimeCollectionLogger_InboxDB")
    except RuntimeError:
        return None
