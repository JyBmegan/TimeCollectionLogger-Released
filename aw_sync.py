import os
import requests
import json
import time
import re
import subprocess
from urllib.parse import urlparse
from datetime import datetime, timedelta, timezone
from config import get_notion_api_key, get_notion_database_id, get_notion_inbox_database_id

NOTION_API_KEY = get_notion_api_key()
DATABASE_ID = get_notion_database_id()
INBOX_DATABASE_ID = get_notion_inbox_database_id()  # 可选，未配置则为 None
AW_API_URL = "http://127.0.0.1:5600/api/0"
AW_SESSION = requests.Session()
AW_SESSION.trust_env = False

RULES_FILE = "rules.json"
STATE_FILE = "state.json"
ICLOUD_RULES = os.path.expanduser("~/Library/Mobile Documents/com~apple~CloudDocs/TimeLogger/rules.json")

def _sync_rules_from_icloud():
    """如果 iCloud 上的规则比本地新，拉过来。"""
    if os.path.exists(ICLOUD_RULES) and os.path.exists(RULES_FILE):
        try:
            if os.path.getmtime(ICLOUD_RULES) > os.path.getmtime(RULES_FILE):
                import shutil
                shutil.copy2(ICLOUD_RULES, RULES_FILE)
        except: pass

def _sync_rules_to_icloud():
    """推送本地规则到 iCloud（忽略权限错误）。"""
    try:
        os.makedirs(os.path.dirname(ICLOUD_RULES), exist_ok=True)
        import shutil
        shutil.copy2(RULES_FILE, ICLOUD_RULES)
    except: pass
IGNORE_LIST = ["System Settings", "Finder", "访达", "loginwindow", "Window Server", "Control Center", "Activity Monitor", "Spotlight", "NotificationCenter", "Terminal", "iTerm2", "IINA", "TimeWidget", "Steam Helper", "系统事件", "日历", "备忘录", "Lark Helper", "飞书", "coreautha"]

CONTAINER_APPS = {
    "browsers": ["Google Chrome", "Safari", "Arc", "Edge"],
    "editors": ["Code", "Cursor", "Sublime Text"],
    "notes": ["Notion", "Obsidian", "Logseq", "Evernote"],
    "office": ["Microsoft Word", "Microsoft Excel", "Microsoft PowerPoint", "Pages", "Numbers"]
}

# AI 对话/智能平台：提取标题中的对话主题，用于区分不同项目
SMART_WEB_DOMAINS = {
    "gemini.google.com": "Gemini",
    "platform.deepseek.com": "DeepSeek",
    "chatgpt.com": "ChatGPT",
    "chat.openai.com": "ChatGPT",
    "claude.ai": "Claude",
}

MULTI_PART_PUBLIC_SUFFIXES = {
    "ac.cn", "com.cn", "edu.cn", "gov.cn", "net.cn", "org.cn",
    "com.hk", "edu.hk", "gov.hk", "net.hk", "org.hk",
    "co.jp", "ne.jp", "or.jp",
    "co.kr", "or.kr",
    "co.uk", "org.uk",
    "com.au", "edu.au", "gov.au", "net.au", "org.au",
}

def _hostname_from_url(url):
    host = (urlparse(url).hostname or "").lower().strip(".")
    if host.startswith("www."):
        host = host[4:]
    return host

def _registrable_domain(host):
    parts = [p for p in host.split(".") if p]
    if len(parts) <= 2:
        return host
    suffix = ".".join(parts[-2:])
    if suffix in MULTI_PART_PUBLIC_SUFFIXES and len(parts) >= 3:
        return ".".join(parts[-3:])
    return suffix

def _clean_browser_title(title):
    for suffix in [" - Google Chrome", " - Safari", " - Arc", " - Edge", " - Firefox"]:
        if title.endswith(suffix):
            title = title[:-len(suffix)]
    return title.strip()

def load_state():
    if os.path.exists(STATE_FILE):
        try:
            with open(STATE_FILE, "r") as f:
                data = json.load(f)
                return datetime.fromisoformat(data["last_check"])
        except: pass
    return datetime.now(timezone.utc) - timedelta(minutes=10)

def save_state(now_time):
    with open(STATE_FILE, "w") as f: json.dump({"last_check": now_time.isoformat()}, f)

def load_rules():
    _sync_rules_from_icloud()
    if os.path.exists(RULES_FILE):
        try:
            with open(RULES_FILE, "r") as f: return json.load(f)
        except: pass
    return {}

def save_rules(rules):
    with open(RULES_FILE, "w", encoding="utf-8") as f: json.dump(rules, f, indent=4, ensure_ascii=False)
    _sync_rules_to_icloud()

# VSCode 内部页面名称（不是真实文件/文件夹，忽略）
_VSCODE_UI_NAMES = {"welcome", "visual studio code", "code", "getting started", "walkthrough", "extensions", "settings", "untitled"}

def _looks_like_file(name):
    """扩展名判定：含 '.' 且不在开头（排除 .git .claude 等隐藏目录）"""
    return '.' in name and not name.startswith('.')

def parse_vscode_project(title):
    # 去掉脏文件标记 ● 和 SSH/Workspace 噪音
    title = re.sub(r'^[●◉○]\s*', '', title)
    title = re.sub(r'\s*\[SSH:\s*[^\]]+\]', '', title)
    title = re.sub(r'\s*\(Workspace\)', '', title)

    parts = re.split(r'\s+[—\-]\s+', title)
    # 去掉末尾的 "Visual Studio Code" 和 VSCode 内部页面名
    clean_parts = []
    for p in parts:
        p = p.strip()
        if not p:
            continue
        if 'visual studio code' in p.lower():
            continue
        if p.lower() in _VSCODE_UI_NAMES:
            continue
        clean_parts.append(p)

    if not clean_parts:
        return None  # 全是 VSCode 内部页面 → 忽略

    # workspace 是最后一段（文件夹/项目根目录名）
    workspace = clean_parts[-1]

    # 如果只剩 workspace（没有前面的文件/子目录层级）→ 直接用
    sub_parts = clean_parts[:-1]
    if not sub_parts:
        return workspace

    # 从后往前找第一个不是文件的层级（目录名），跳过所有文件名
    for part in reversed(sub_parts):
        if not _looks_like_file(part):
            return f"{workspace} / {part}"

    # 全是文件 → 只用 workspace 级别
    return workspace

def parse_office_document(title, app):
    """从 Office 窗口标题提取文档名（类似 VSCode 提取项目名）"""
    # 处理英文/中文破折号和连字符（macOS 用 —，Windows 用 -）
    # 去掉末尾的 " — AppName" 或 " - AppName"
    clean = re.sub(r'\s*[—\-]\s*' + re.escape(app) + r'\s*$', '', title)
    # 也去掉不带分隔符的 app 名称
    clean = clean.replace(app, '').strip()
    # 去掉前后残留的标点
    clean = clean.strip(' —-–    ').strip()
    # 保留常见临时/无意义标题的原始值（后续仍需用户分类确认）
    return clean if clean else None

# Office 窗口标题中常见的无关后缀（macOS 会在标题末尾追加这些标记）
_OFFICE_NOISE_SUFFIXES = [
    r'\s*[—\-]\s*只读',
    r'\s*[—\-]\s*兼容性',
    r'\s*[—\-]\s*Read-Only',
    r'\s*[—\-]\s*Compatibility\s+Mode',
    r'\s*[—\-]\s*Protected\s+View',
    r'\s*[—\-]\s*受保护的视图',
    r'\s*[—\-]\s*Read\s+Only',
]

def _clean_display_name(context_name):
    """生成干净的显示名，去掉 Office 标题中的「只读」「兼容性」等后缀。"""
    # 只清理 Office 和笔记类应用
    doc_apps = CONTAINER_APPS.get("office", []) + CONTAINER_APPS.get("notes", [])
    for app in doc_apps:
        prefix = app + ": "
        if context_name.startswith(prefix):
            name = context_name[len(prefix):]
            # 反复去掉尾部噪音后缀
            changed = True
            while changed:
                changed = False
                for pattern in _OFFICE_NOISE_SUFFIXES:
                    new_name = re.sub(pattern + r'$', '', name)
                    if new_name != name:
                        name = new_name
                        changed = True
            name = name.strip()
            if name:
                return name
            return context_name  # 清理后为空则回退原值
    return context_name

def extract_context_identifier(app, title, url):
    if app in CONTAINER_APPS["browsers"]:
        try:
            full_domain = _hostname_from_url(url)
            if not full_domain: return None

            # AI 对话平台：先按完整域名匹配（gemini.google.com），
            # 再提取对话主题
            platform = SMART_WEB_DOMAINS.get(full_domain)
            if platform:
                cleaned = _clean_browser_title(title)
                for suffix in [f" - Google {platform}", f" - {platform}"]:
                    if cleaned.endswith(suffix):
                        cleaned = cleaned[:-len(suffix)]
                cleaned = cleaned.strip()
                if cleaned and cleaned != platform and cleaned != f"Google {platform}":
                    return f"{platform}: {cleaned[:40]}"
                return platform

            # 普通网站：提取可注册域名；例如 feishu.cn、example.com.cn。
            # 不能把 example.com.cn 压成 com.cn，否则一条规则会误伤所有 .com.cn 网站。
            main_domain = _registrable_domain(full_domain)
            return f"Web: {main_domain}"
        except: return None
    elif app in CONTAINER_APPS["editors"]:
        if app == "Code":
            proj = parse_vscode_project(title)
            if proj is None:
                return None  # VSCode 内部页面 → 不记录
            return f"VSCode: {proj}"
        return f"{app}: {title[:20]}"
    elif app in CONTAINER_APPS["notes"] or app in CONTAINER_APPS["office"]:
        clean_title = parse_office_document(title, app)
        if clean_title:
            return f"{app}: {clean_title[:40]}"
        return f"{app}: 未命名"
    return app

def _parse_notion_dt(value):
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None

def _date_ranges_touch(a_start, a_end, b_start, b_end, gap_seconds):
    return a_start <= b_end + timedelta(seconds=gap_seconds) and b_start <= a_end + timedelta(seconds=gap_seconds)

def _merged_duration_minutes(existing_duration, incoming_duration, existing_start, existing_end, incoming_start, incoming_end):
    existing_duration = int(existing_duration or max(0, (existing_end - existing_start).total_seconds() // 60))
    incoming_duration = int(incoming_duration)
    incoming_sec = max(0, (incoming_end - incoming_start).total_seconds())
    overlap_sec = max(
        0,
        (min(existing_end, incoming_end) - max(existing_start, incoming_start)).total_seconds()
    )
    smaller_span = max(1, min(
        (existing_end - existing_start).total_seconds(),
        incoming_sec,
    ))
    if overlap_sec / smaller_span >= 0.5:
        return max(existing_duration, incoming_duration)
    return max(0, existing_duration + incoming_duration - int(overlap_sec // 60))

def _find_existing_notion_session(name, cat, proj, start_time, end_time):
    gap = _merge_gap_for(cat)
    query_start = start_time - timedelta(hours=2)
    query_end = end_time + timedelta(seconds=max(gap, 60))
    url = f"https://api.notion.com/v1/databases/{DATABASE_ID}/query"
    headers = {
        "Authorization": f"Bearer {NOTION_API_KEY}",
        "Content-Type": "application/json",
        "Notion-Version": "2022-06-28"
    }
    body = {
        "filter": {
            "and": [
                {"property": "App/Task", "title": {"equals": name}},
                {"property": "Time", "date": {"on_or_after": query_start.isoformat()}},
                {"property": "Time", "date": {"on_or_before": query_end.isoformat()}},
            ]
        },
        "sorts": [{"property": "Time", "direction": "ascending"}],
        "page_size": 100,
    }
    candidates = []
    while True:
        res = requests.post(url, headers=headers, json=body, timeout=15)
        if res.status_code != 200:
            raise RuntimeError(f"Notion lookup failed: {res.status_code} {res.text[:200]}")
        data = res.json()
        for page in data.get("results", []):
            props = page.get("properties", {})
            if _get_select(props.get("Category", {})) != cat or _get_select(props.get("Project", {})) != proj:
                continue
            date_prop = props.get("Time", {}).get("date") or {}
            existing_start = _parse_notion_dt(date_prop.get("start"))
            existing_end = _parse_notion_dt(date_prop.get("end")) or existing_start
            if not existing_start or not existing_end:
                continue
            if _date_ranges_touch(existing_start, existing_end, start_time, end_time, gap):
                candidates.append({
                    "id": page["id"],
                    "start": existing_start,
                    "end": existing_end,
                    "duration": props.get("Duration", {}).get("number") or 0,
                })
        if not data.get("has_more"):
            break
        body["start_cursor"] = data.get("next_cursor")

    if not candidates:
        return None
    candidates.sort(key=lambda item: (item["start"], item["end"]))
    return candidates[0]

def push_to_notion(name, cat, proj, duration_mins, start_time, end_time):
    return _push_to_notion_result(name, cat, proj, duration_mins, start_time, end_time) is not None


def _push_to_notion_result(name, cat, proj, duration_mins, start_time, end_time):
    """Push one session and return its Notion page ID on success.

    The boolean ``push_to_notion`` API is kept for the desktop collector. The
    mobile bridge needs the page ID so CloudKit can hide a mobile entry once it
    is represented by the exported Notion snapshot.
    """
    # 合并后的记录低于 3 分钟不上传。
    if duration_mins < 3:
        print(f"丢弃短时碎片: {name} ({duration_mins}m)")
        return None
        
    headers = {
        "Authorization": f"Bearer {NOTION_API_KEY}",
        "Content-Type": "application/json",
        "Notion-Version": "2022-06-28"
    }
    data = {
        "parent": {"database_id": DATABASE_ID},
        "properties": {
            "App/Task": {"title": [{"text": {"content": name}}]},
            "Category": {"select": {"name": cat}},
            "Project": {"select": {"name": proj}},
            "Duration": {"number": duration_mins},
            "Time": {"date": {"start": start_time.isoformat(), "end": end_time.isoformat()}}
        }
    }
    for _ in range(3):
        try:
            existing = _find_existing_notion_session(name, cat, proj, start_time, end_time)
            if existing:
                merged_start = min(existing["start"], start_time)
                merged_end = max(existing["end"], end_time)
                data = {
                    "properties": {
                        "Category": {"select": {"name": cat}},
                        "Project": {"select": {"name": proj}},
                        "Duration": {
                            "number": _merged_duration_minutes(
                                existing["duration"], duration_mins,
                                existing["start"], existing["end"],
                                start_time, end_time,
                            )
                        },
                        "Time": {"date": {"start": merged_start.isoformat(), "end": merged_end.isoformat()}}
                    }
                }
                res = requests.patch(f"https://api.notion.com/v1/pages/{existing['id']}", headers=headers, json=data, timeout=10)
                action = "已合并"
            else:
                res = requests.post("https://api.notion.com/v1/pages", headers=headers, json=data, timeout=10)
                action = "已同步"
            if res.status_code in (200, 201):
                print(f"{action}: [{name}] -> {cat}/{proj} ({duration_mins}m)")
                return {
                    "page_id": res.json().get("id", existing["id"] if existing else ""),
                    "action": action,
                }
            print(f"Notion 写入失败: {res.status_code} {res.text[:200]}")
        except Exception as e:
            print(f"Notion 写入异常: {e}")
            time.sleep(2)
    return None

IDLE_FALLBACK_SECONDS = 180


def _parse_aw_datetime(value):
    """Parse ActivityWatch timestamps while keeping every comparison UTC-aware."""
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def _utc_now():
    return datetime.now(timezone.utc)


def _merge_periods(periods):
    """Union overlapping AFK ranges so repeated watcher heartbeats count once."""
    merged = []
    for start, end in sorted(periods):
        if start >= end:
            continue
        if merged and start <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(merged[-1][1], end))
        else:
            merged.append((start, end))
    return merged


def _subtract_periods(start, end, excluded_periods):
    """Return active fragments after removing AFK ranges from one window event."""
    fragments = []
    cursor = start
    for blocked_start, blocked_end in excluded_periods:
        if blocked_end <= cursor:
            continue
        if blocked_start >= end:
            break
        if cursor < blocked_start:
            fragments.append((cursor, min(blocked_start, end)))
        cursor = max(cursor, blocked_end)
        if cursor >= end:
            break
    if cursor < end:
        fragments.append((cursor, end))
    return [(fragment_start, fragment_end) for fragment_start, fragment_end in fragments if fragment_start < fragment_end]


def _mac_idle_seconds():
    """Read the system-wide HID idle time when the AFK watcher is temporarily down."""
    try:
        result = subprocess.run(
            ["/usr/sbin/ioreg", "-c", "IOHIDSystem", "-r", "-d", "1"],
            capture_output=True,
            text=True,
            timeout=3,
            check=True,
        )
        match = re.search(r'"HIDIdleTime"\s*=\s*(\d+)', result.stdout)
        return int(match.group(1)) / 1_000_000_000 if match else 0
    except (OSError, subprocess.SubprocessError, ValueError):
        return 0


def _kernel_idle_period(query_start, query_end):
    """Return the current idle tail only for a live query, never for history."""
    now = _utc_now()
    if abs((query_end - now).total_seconds()) > 90:
        return None

    idle_seconds = _mac_idle_seconds()
    if idle_seconds < IDLE_FALLBACK_SECONDS:
        return None

    period_end = min(query_end, now)
    period_start = max(query_start, period_end - timedelta(seconds=idle_seconds))
    return (period_start, period_end) if period_start < period_end else None


def fetch_and_cut_events(start_iso, end_iso):
    try:
        bucket_resp = AW_SESSION.get(f"{AW_API_URL}/buckets/", timeout=15)
        bucket_resp.raise_for_status()
        buckets = bucket_resp.json()
        win_bucket = next((b for b in buckets if "aw-watcher-window" in b), None)
        afk_bucket = next((b for b in buckets if "aw-watcher-afk" in b), None)
        web_bucket = next((b for b in buckets if "aw-watcher-web" in b), None)

        if not win_bucket:
            print("  -> window bucket 缺失，未发现 ActivityWatch 窗口记录")
            return [], [], {}
        if not afk_bucket:
            print("  -> AFK bucket 缺失，跳过离席检测")

        # requests 的 params 不会对 + 编码，导致 +00:00 变成空格，AW 解析失败
        start_enc = start_iso.replace("+", "%2B")
        end_enc = end_iso.replace("+", "%2B")
        qs = f"?start={start_enc}&end={end_enc}"
        win_resp = AW_SESSION.get(f"{AW_API_URL}/buckets/{win_bucket}/events{qs}", timeout=60)
        win_resp.raise_for_status()
        win_events = win_resp.json()
        if afk_bucket:
            afk_resp = AW_SESSION.get(f"{AW_API_URL}/buckets/{afk_bucket}/events{qs}", timeout=30)
            afk_resp.raise_for_status()
            afk_events = afk_resp.json()
        else:
            afk_events = []

        # 拉取网页浏览历史 (Chrome watcher-web)
        web_url_map = {}  # time_slot -> url
        if web_bucket:
            try:
                web_resp = AW_SESSION.get(f"{AW_API_URL}/buckets/{web_bucket}/events{qs}", timeout=30)
                web_resp.raise_for_status()
                web_events = web_resp.json()
                for we in web_events:
                    ts = datetime.fromisoformat(we['timestamp'].replace('Z', '+00:00'))
                    url = we['data'].get('url', '')
                    if url:
                        # 以分钟为槽位，把 URL 填进去
                        slot = ts.replace(second=0, microsecond=0)
                        if slot not in web_url_map:
                            web_url_map[slot] = url
            except Exception:
                pass

        query_start = _parse_aw_datetime(start_iso)
        query_end = _parse_aw_datetime(end_iso)
        afk_periods = []
        real_afk_events = []
        for e in afk_events:
            if e['data'].get('status') == 'afk':
                st = max(_parse_aw_datetime(e['timestamp']), query_start)
                ed = min(_parse_aw_datetime(e['timestamp']) + timedelta(seconds=e['duration']), query_end)
                if st < ed:
                    cut_event = dict(e)
                    cut_event['timestamp'] = st.isoformat()
                    cut_event['duration'] = (ed - st).total_seconds()
                    real_afk_events.append(cut_event)
                    afk_periods.append((st, ed))

        # The AFK watcher can occasionally lose its server connection.  For the
        # current five-minute window, macOS still exposes a reliable idle tail.
        idle_period = _kernel_idle_period(query_start, query_end)
        if idle_period:
            afk_periods.append(idle_period)

        afk_periods = _merge_periods(afk_periods)

        real_win_events = []
        for w in win_events:
            raw_start = _parse_aw_datetime(w['timestamp'])
            raw_end = raw_start + timedelta(seconds=w['duration'])

            # ActivityWatch returns a currently-open heartbeat even when its
            # timestamp predates the requested range.  Process only the fresh
            # intersection, otherwise every five-minute scan re-adds the whole
            # multi-hour event.
            w_st = max(raw_start, query_start)
            w_ed = min(raw_end, query_end)
            if w_st >= w_ed:
                continue

            for segment_start, segment_end in _subtract_periods(w_st, w_ed, afk_periods):
                actual_duration = (segment_end - segment_start).total_seconds()
                if actual_duration <= 3:
                    continue

                cut_event = dict(w)
                cut_event['data'] = dict(w.get('data') or {})
                cut_event['timestamp'] = segment_start.isoformat()
                cut_event['duration'] = actual_duration

                # 为浏览器窗口补上 URL（扫描窗口跨度的每分钟槽位）
                app = cut_event['data'].get('app', '')
                if app in CONTAINER_APPS["browsers"] and not cut_event['data'].get('url'):
                    cursor = segment_start.replace(second=0, microsecond=0)
                    end_slot = segment_end.replace(second=0, microsecond=0)
                    while cursor <= end_slot:
                        if cursor in web_url_map:
                            cut_event['data']['url'] = web_url_map[cursor]
                            break
                        cursor += timedelta(minutes=1)
                real_win_events.append(cut_event)

        fallback_note = "，使用 macOS 空闲兜底" if idle_period else ""
        print(f"  -> 分析: {len(real_win_events)} 条活跃窗口记录 (web: {len(web_url_map)} 条){fallback_note}")
        return real_win_events, real_afk_events, web_url_map
    except requests.RequestException as e:
        print(f"  -> ActivityWatch 读取失败: {e}")
        return None, None, {}
    except Exception as e:
        print(f"  -> ActivityWatch 数据解析失败: {e}")
        return None, None, {}

# ---------- 缓冲区配置 ----------
SAME_KEY_MERGE_GAP = 600       # 通用同 key 缝合间隔 10min（会被下面覆盖）

# 按分类的合并窗口：同一个项目，间隔多久内继续算同一段
CATEGORY_MERGE_GAP = {
    "Research": 1800,          # 30min — 项目工作允许较长中断
    "Exploration": 1800,
    "Work": 1800,
    "Entertainment": 300,      # 5min — 聊天/社交短间隔才算一次
    "Web": 300,                # 5min — 网页浏览碎片较多，短间隔合并
    "Offline": 900,
}
CATEGORY_MERGE_GAP_DEFAULT = 600

def _merge_gap_for(category):
    return CATEGORY_MERGE_GAP.get(category, CATEGORY_MERGE_GAP_DEFAULT)

STABILITY_TIMEOUT = 300        # 超过 5min 没活动 → 可以推送
LONG_SESSION_THRESHOLD = 3600  # 持续 1h+ → 立刻推送
MAX_BUFFER_SIZE = 30           # 缓冲区上限

CATEGORY_MIN_DURATION = {}
CATEGORY_MIN_DURATION_DEFAULT = 3  # 所有端统一：先合并，再保留至少 3 分钟的记录

PENDING_TIME_PATH = os.path.expanduser("~/.timecollectionlogger/pending_time.json")
MOBILE_INBOX_PATH = os.path.expanduser("~/.timecollectionlogger/mobile_inbox.json")
MOBILE_ACK_PATH = os.path.expanduser("~/.timecollectionlogger/mobile_sync_ack.json")


def _atomic_write_json(path, data):
    """Write bridge state atomically so the Swift bridge never reads partial JSON."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp_path = f"{path}.tmp"
    with open(tmp_path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
    os.replace(tmp_path, path)


def _load_mobile_ack():
    if not os.path.exists(MOBILE_ACK_PATH):
        return {}
    try:
        with open(MOBILE_ACK_PATH, encoding="utf-8") as f:
            raw = json.load(f)
        acknowledgements = raw.get("acknowledgements", []) if isinstance(raw, dict) else []
        return {
            item["id"]: item for item in acknowledgements
            if isinstance(item, dict) and item.get("id")
        }
    except (OSError, json.JSONDecodeError):
        return {}


def _save_mobile_ack(acknowledgements):
    _atomic_write_json(MOBILE_ACK_PATH, {
        "version": 1,
        "updated": datetime.now(timezone.utc).isoformat(),
        "acknowledgements": list(acknowledgements.values()),
    })


def _load_mobile_inbox():
    """Load untrusted bridge input without ever letting malformed rows stop AW."""
    if not os.path.exists(MOBILE_INBOX_PATH):
        return []
    try:
        with open(MOBILE_INBOX_PATH, encoding="utf-8") as f:
            raw = json.load(f)
        entries = raw.get("entries", []) if isinstance(raw, dict) else []
        return entries if isinstance(entries, list) else []
    except (OSError, json.JSONDecodeError):
        return []


def _mobile_entry_fields(entry):
    """Validate the narrow, versioned mobile bridge record before a Notion write."""
    if not isinstance(entry, dict):
        raise ValueError("entry is not an object")
    entry_id = str(entry.get("id", "")).strip()
    name = str(entry.get("name", "")).strip()
    category = str(entry.get("category", "")).strip()
    project = str(entry.get("project", "")).strip()
    if not all((entry_id, name, category, project)):
        raise ValueError("id, name, category, and project are required")

    start = datetime.fromisoformat(str(entry.get("start", "")).replace("Z", "+00:00"))
    end = datetime.fromisoformat(str(entry.get("end", "")).replace("Z", "+00:00"))
    if start.tzinfo is None or end.tzinfo is None or end <= start:
        raise ValueError("start/end must be ordered ISO-8601 timestamps with time zones")

    duration = int(entry.get("durationMin", 0))
    if duration < 3:
        raise ValueError("durationMin must be at least 3")
    return entry_id, name, category, project, duration, start, end


def _process_mobile_inbox():
    """Push CloudKit entries through the existing Notion upsert path exactly once.

    The Mac bridge owns ``mobile_inbox.json``. This daemon owns the append-only
    acknowledgement file, so a bridge restart cannot cause duplicate Notion
    pages before it observes an acknowledgement.
    """
    acknowledgements = _load_mobile_ack()
    changed = False
    for entry in _load_mobile_inbox():
        entry_id = str(entry.get("id", "")).strip() if isinstance(entry, dict) else ""
        if entry_id and entry_id in acknowledgements:
            continue
        try:
            entry_id, name, category, project, duration, start, end = _mobile_entry_fields(entry)
            result = _push_to_notion_result(name, category, project, duration, start, end)
            if result is None:
                continue
            acknowledgements[entry_id] = {
                "id": entry_id,
                "notionPageId": result["page_id"],
                "syncedAt": datetime.now(timezone.utc).isoformat(),
            }
            changed = True
            print(f"移动端已确认: {entry_id[:8]} -> {result['page_id']}")
        except (TypeError, ValueError) as e:
            print(f"跳过无效移动端条目: {e}")
    if changed:
        _save_mobile_ack(acknowledgements)
    return changed

def _load_pending_time():
    if not os.path.exists(PENDING_TIME_PATH):
        return {}
    try:
        with open(PENDING_TIME_PATH) as f:
            raw = json.load(f)
        # {context_key: [{"name":..., "start":..., "end":..., "durationMin":...}, ...]}
        return raw
    except:
        return {}

def _save_pending_time(pending):
    os.makedirs(os.path.dirname(PENDING_TIME_PATH), exist_ok=True)
    with open(PENDING_TIME_PATH, 'w') as f:
        json.dump(pending, f, ensure_ascii=False)

def _pending_entry_from_session(sess, mins):
    return {
        "name": sess['name'],
        "start": sess['start'].isoformat(),
        "end": sess['end'].isoformat(),
        "durationMin": mins,
    }

def _pending_entry_key(entry):
    return (entry.get("name", ""), entry.get("start", ""), entry.get("end", ""))

def _append_pending_session(ctx_key, sess, mins):
    """Add a pending session once; repeated historical scans can otherwise inflate time."""
    pending = _load_pending_time()
    entries = pending.setdefault(ctx_key, [])
    entry = _pending_entry_from_session(sess, mins)
    if any(_pending_entry_key(existing) == _pending_entry_key(entry) for existing in entries):
        return False
    entries.append(entry)
    _save_pending_time(pending)
    return True

def _coalesce_pending_entries(entries):
    """Collapse duplicate/overlapping pending entries before replaying them to Notion."""
    parsed = []
    passthrough = []
    for entry in entries:
        try:
            start = datetime.fromisoformat(entry["start"])
            end = datetime.fromisoformat(entry["end"])
            if end < start:
                start, end = end, start
            parsed.append((entry.get("name", ""), start, end))
        except Exception:
            if entry not in passthrough:
                passthrough.append(entry)

    grouped = {}
    for name, start, end in parsed:
        grouped.setdefault(name, []).append((start, end))

    result = []
    for name, intervals in grouped.items():
        intervals.sort(key=lambda item: item[0])
        merged = []
        for start, end in intervals:
            if merged and start <= merged[-1][1]:
                merged[-1] = (merged[-1][0], max(merged[-1][1], end))
            else:
                merged.append((start, end))
        for start, end in merged:
            mins = int((end - start).total_seconds() // 60)
            if mins >= 3:
                result.append({
                    "name": name,
                    "start": start.isoformat(),
                    "end": end.isoformat(),
                    "durationMin": mins,
                })

    result.sort(key=lambda entry: entry.get("start", ""))
    return result + passthrough

def _push_session(sess):
    ctx_key = sess.get('context_key', '')

    # 自动分类 → 存入待处理队列 + 收件箱，不推主表
    if sess.get('is_auto') and ctx_key and INBOX_DATABASE_ID:
        mins = int(sess['duration'] // 60)
        if mins >= 3:
            added = _append_pending_session(ctx_key, sess, mins)
            _inbox_push(ctx_key, sess['name'])
            if added:
                print(f"⏳ 待分类: {sess['name'][:50]} ({mins}m) → 收件箱")
            else:
                print(f"跳过重复待分类: {sess['name'][:50]} ({mins}m)")
        return False

    # 已有用户规则 → 直接推主表
    return push_to_notion(
        sess['name'], sess['category'], sess['project'],
        int(sess['duration'] // 60), sess['start'], sess['end'])

_WIDGET_EXPORT_LAST = None
_RULES_SYNC_LAST = None
BUFFER_DUMP_PATH = os.path.expanduser("~/.timecollectionlogger/buffer_dump.json")
BUFFER_PERSIST_PATH = os.path.expanduser("~/.timecollectionlogger/session_buffer.json")

def _save_buffer_to_disk(session_buffer):
    """持久化 session buffer，守护进程重启后恢复。"""
    os.makedirs(os.path.dirname(BUFFER_PERSIST_PATH), exist_ok=True)
    serializable = []
    for s in session_buffer:
        d = dict(s)
        d['start'] = d['start'].isoformat()
        d['end'] = d['end'].isoformat()
        d['last_active'] = d['last_active'].isoformat()
        serializable.append(d)
    with open(BUFFER_PERSIST_PATH, 'w') as f:
        json.dump(serializable, f)

def _load_buffer_from_disk():
    """恢复上次持久化的 session buffer。"""
    if not os.path.exists(BUFFER_PERSIST_PATH):
        return []
    try:
        with open(BUFFER_PERSIST_PATH) as f:
            data = json.load(f)
        restored = []
        for d in data:
            d['start'] = datetime.fromisoformat(d['start'])
            d['end'] = datetime.fromisoformat(d['end'])
            d['last_active'] = datetime.fromisoformat(d['last_active'])
            restored.append(d)
        return restored
    except Exception:
        return []


def _trim_buffered_idle_tail(session_buffer):
    """Trim an already-persisted active tail after a daemon restart.

    Without this, a restart during an AFK watcher outage could retain an
    unsent session whose final idle minutes were collected before the fallback
    code was loaded.
    """
    idle_seconds = _mac_idle_seconds()
    if idle_seconds < IDLE_FALLBACK_SECONDS:
        return session_buffer, False

    idle_start = _utc_now() - timedelta(seconds=idle_seconds)
    trimmed = []
    changed = False
    for sess in session_buffer:
        if sess['end'] <= idle_start:
            trimmed.append(sess)
            continue

        active_end = min(sess['end'], idle_start)
        if sess['start'] >= active_end:
            changed = True
            print(f"丢弃空闲期间的恢复 session: {sess['name'][:40]}")
            continue

        discarded = (sess['end'] - active_end).total_seconds()
        updated = dict(sess)
        updated['end'] = active_end
        updated['last_active'] = min(sess['last_active'], active_end)
        updated['duration'] = max(0, sess['duration'] - discarded)
        if updated['duration'] >= 5:
            trimmed.append(updated)
        else:
            print(f"丢弃空闲裁剪后的短 session: {sess['name'][:40]}")
        changed = True
        print(f"裁剪恢复 session 的空闲尾部: {sess['name'][:40]}")
    return trimmed, changed

# ---- Inbox（收件箱）：将未归类的独特活动推送到 Notion 表格，供用户统一分类 ----

_NOTION_HEADERS = {
    "Authorization": f"Bearer {NOTION_API_KEY}",
    "Content-Type": "application/json",
    "Notion-Version": "2022-06-28",
}

_INBOX_CACHE = {}  # {context_key: {"id": page_id, "status": "待分类"|"已分类", "cat": ..., "proj": ...}}
_INBOX_CACHE_LOADED = False

def _inbox_load_cache():
    """从 Notion Inbox DB 加载所有条目到内存缓存。"""
    global _INBOX_CACHE, _INBOX_CACHE_LOADED
    if not INBOX_DATABASE_ID:
        _INBOX_CACHE_LOADED = True
        return
    _INBOX_CACHE = {}
    url = f"https://api.notion.com/v1/databases/{INBOX_DATABASE_ID}/query"
    body = {"page_size": 100}
    has_more = True
    while has_more:
        try:
            r = requests.post(url, headers=_NOTION_HEADERS, json=body, timeout=15)
            if r.status_code != 200:
                break
            data = r.json()
            for page in data.get("results", []):
                props = page.get("properties", {})
                ctx_key = _get_rich_text(props.get("Context Key", {}))
                status = _get_select(props.get("Status", {}))
                # 从 Category / Project select 字段读取分类
                cat = _get_select(props.get("Category", {}))
                proj = _get_select(props.get("Project", {}))
                if ctx_key:
                    _INBOX_CACHE[ctx_key] = {
                        "id": page["id"],
                        "status": status,
                        "cat": cat,
                        "proj": proj,
                    }
            has_more = data.get("has_more", False)
            if has_more:
                body["start_cursor"] = data.get("next_cursor")
        except Exception:
            break
    _INBOX_CACHE_LOADED = True


def _get_rich_text(prop):
    """从 rich_text 属性提取纯文本。"""
    rt = prop.get("rich_text", [])
    return rt[0].get("plain_text", "") if rt else ""


def _inbox_push(context_key, display_name):
    """如果 inbox 中尚无此 context_key，创建一条「待分类」条目。"""
    if not INBOX_DATABASE_ID:
        return
    if not _INBOX_CACHE_LOADED:
        _inbox_load_cache()

    # 已存在于缓存中 → 不重复创建
    if context_key in _INBOX_CACHE:
        return

    data = {
        "parent": {"database_id": INBOX_DATABASE_ID},
        "properties": {
            "App/Task": {"title": [{"text": {"content": display_name[:100]}}]},
            "Context Key": {"rich_text": [{"text": {"content": context_key[:200]}}]},
        }
    }
    # 尝试添加 Status 属性（如果 DB 有的话）
    try:
        data["properties"]["Status"] = {"select": {"name": "待分类"}}
    except Exception:
        pass

    try:
        r = requests.post("https://api.notion.com/v1/pages",
                          headers=_NOTION_HEADERS, json=data, timeout=10)
        if r.status_code == 200:
            page = r.json()
            _INBOX_CACHE[context_key] = {
                "id": page["id"],
                "status": "待分类",
                "cat": "",
                "proj": "",
            }
            print(f"  📥 收件箱: +{display_name[:50]}")
    except Exception as e:
        pass  # inbox 推送失败不阻塞主流程


def _inbox_sync_rules(rules):
    """从 Inbox 中读取「已分类」条目，更新 rules.json。
    同时也更新主时间表中所有匹配的过往条目。"""
    if not INBOX_DATABASE_ID:
        return False
    if not _INBOX_CACHE_LOADED:
        _inbox_load_cache()

    changed = False
    pending_changed = False
    pending = _load_pending_time()
    for ctx_key, item in _INBOX_CACHE.items():
        if item["status"] in ("已分类", "已同步") and item["cat"] and item["proj"]:
            if ctx_key not in rules or rules[ctx_key] != [item["cat"], item["proj"]]:
                rules[ctx_key] = [item["cat"], item["proj"]]
                changed = True

            # 把待处理队列中的时间数据推到主表
            if ctx_key in pending:
                entries = _coalesce_pending_entries(pending[ctx_key])
                if entries != pending[ctx_key]:
                    pending[ctx_key] = entries
                    pending_changed = True
                pushed = 0
                failed_entries = []
                sample_name = entries[0]["name"] if entries else ctx_key
                for entry in entries:
                    start_dt = datetime.fromisoformat(entry["start"])
                    end_dt = datetime.fromisoformat(entry["end"])
                    if push_to_notion(entry["name"], item["cat"], item["proj"],
                                      entry["durationMin"], start_dt, end_dt):
                        pushed += 1
                    else:
                        failed_entries.append(entry)
                if pushed:
                    print(f"  📤 从待处理推送了 {pushed} 条「{sample_name[:30]}」→ {item['cat']}/{item['proj']}")
                if failed_entries:
                    pending[ctx_key] = failed_entries
                else:
                    del pending[ctx_key]
                pending_changed = True

            # 更新主表中已有条目
            _update_main_db_entries(ctx_key, item["cat"], item["proj"])

            # 把 inbox 条目标记为"已同步"
            if ctx_key not in pending and item["status"] != "已同步":
                try:
                    requests.patch(
                        f"https://api.notion.com/v1/pages/{item['id']}",
                        headers=_NOTION_HEADERS,
                        json={"properties": {"Status": {"select": {"name": "已同步"}}}},
                        timeout=10,
                    )
                    item["status"] = "已同步"
                except Exception:
                    pass
    if pending_changed:
        _save_pending_time(pending)
    return changed


def _update_main_db_entries(ctx_key, cat, proj):
    """在 Notion 主时间表中搜索匹配 context_key 的条目，更新分类。"""
    url = f"https://api.notion.com/v1/databases/{DATABASE_ID}/query"
    # 搜索 App/Task 标题包含 ctx_key 关键词的条目
    # ctx_key 格式如 "microsoft word: cv_jiayubao"，取冒号后的部分搜索
    search_term = ctx_key.split(": ", 1)[-1] if ": " in ctx_key else ctx_key
    body = {
        "filter": {
            "property": "App/Task",
            "title": {"contains": search_term[:50]},
        },
        "page_size": 100,
    }
    updated = 0
    has_more = True
    while has_more and updated < 200:
        try:
            r = requests.post(url, headers=_NOTION_HEADERS, json=body, timeout=15)
            if r.status_code != 200:
                break
            data = r.json()
            for page in data.get("results", []):
                props = page.get("properties", {})
                # 精确匹配 context_key（通过 App/Task 的原始标题）
                name = _get_title(props.get("App/Task", {}))
                if not name:
                    continue
                # 更新 Category 和 Project
                requests.patch(
                    f"https://api.notion.com/v1/pages/{page['id']}",
                    headers=_NOTION_HEADERS,
                    json={
                        "properties": {
                            "Category": {"select": {"name": cat}},
                            "Project": {"select": {"name": proj}},
                        }
                    },
                    timeout=10,
                )
                updated += 1
            has_more = data.get("has_more", False)
            if has_more:
                body["start_cursor"] = data.get("next_cursor")
        except Exception:
            break
    if updated:
        print(f"  🔄 已更新 {updated} 条过往「{search_term[:30]}」→ {cat}/{proj}")


def _dump_buffer_for_widget(session_buffer):
    """把当前缓冲区写到本地文件，供 widget 展示今天未推送数据。"""
    os.makedirs(os.path.dirname(BUFFER_DUMP_PATH), exist_ok=True)
    entries = []
    for s in session_buffer:
        entries.append({
            "category": s["category"], "project": s["project"],
            "start": s["start"].isoformat(), "end": s["end"].isoformat(),
            "name": s["name"],
            "durationMin": int(s["duration"] // 60),
        })
    with open(BUFFER_DUMP_PATH, "w") as f:
        json.dump({"entries": entries}, f)

def _export_widget_cache(session_buffer=None, force=False):
    """每次扫描周期刷新 widget JSON（但最多每 10 分钟一次）。"""
    global _WIDGET_EXPORT_LAST
    now = datetime.now(timezone.utc)
    if not force and _WIDGET_EXPORT_LAST and (now - _WIDGET_EXPORT_LAST).total_seconds() < 180:
        if session_buffer:
            _dump_buffer_for_widget(session_buffer)
        return

    if session_buffer:
        _dump_buffer_for_widget(session_buffer)

    import sys
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "widget_export.py")
    subprocess.run(
        [sys.executable, script],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        timeout=30
    )
    _WIDGET_EXPORT_LAST = now

def _drain_buffer(buffer, now, force=False, rules=None):
    """推出所有满足条件的 session，返回剩余 buffer。"""
    # 用最新规则刷新 session 的分类
    if rules:
        for sess in buffer:
            ctx_key = sess.get('context_key', '')
            rule = rules.get(ctx_key) if ctx_key else None
            if not rule:
                name_key = sess.get('name', '').lower()
                rule = rules.get(name_key) if name_key else None
            if rule:
                new_cat, new_proj = rule
                # 如果规则里还是 Pending/Uncategorized → 不采用，保留原分类
                if "Uncategorized" in (new_cat, new_proj) or "Pending" in (new_cat, new_proj) or "IGNORE" in (new_cat, new_proj):
                    continue
                sess['category'], sess['project'] = new_cat, new_proj
                sess['key'] = f"{sess['name']}|{sess['category']}|{sess['project']}"
                sess['is_auto'] = False

    remaining = []
    to_push = []
    for sess in buffer:
        # 只有 IGNORE 才丢弃；Uncategorized/Pending 也正常推送，用户可在 Notion 中手动归类
        cat, proj = sess.get('category', ''), sess.get('project', '')
        if "IGNORE" in (cat, proj):
            continue

        inactive_sec = (now - sess['last_active']).total_seconds()
        total_sec = (now - sess['start']).total_seconds()
        if force or inactive_sec > STABILITY_TIMEOUT or total_sec > LONG_SESSION_THRESHOLD:
            to_push.append(sess)
        else:
            remaining.append(sess)

    # 合并同 key 的待推送 session
    to_push.sort(key=lambda s: s['start'])
    merged = []
    for sess in to_push:
        if merged and merged[-1]['key'] == sess['key']:
            gap = (sess['start'] - merged[-1]['end']).total_seconds()
            mg = _merge_gap_for(sess.get('category', ''))
            if gap < mg:
                merged[-1]['end'] = max(merged[-1]['end'], sess['end'])
                merged[-1]['duration'] += sess['duration']
                continue
        merged.append(sess)

    for sess in merged:
        mins = int(sess['duration'] // 60)
        min_dur = CATEGORY_MIN_DURATION.get(sess.get('category', ''), CATEGORY_MIN_DURATION_DEFAULT)
        inactive_sec = (now - sess['last_active']).total_seconds()
        if mins >= min_dur:
            _push_session(sess)
        elif inactive_sec <= STABILITY_TIMEOUT and not force:
            # 还有机会增长，放回缓冲区
            remaining.append(sess)
        else:
            # 已经稳定但不够最小粒度 → 丢弃（Notion 写入也会再校验）
            if mins >= 1:
                print(f"丢弃短 session: {sess['name'][:40]} ({mins}m, 需 ≥{min_dur}m)")

    return remaining

def daemon_loop():
    print("Start！")
    session_buffer = _load_buffer_from_disk()
    session_buffer, trimmed_idle_tail = _trim_buffered_idle_tail(session_buffer)
    if trimmed_idle_tail:
        _save_buffer_to_disk(session_buffer)
    if session_buffer:
        print(f"从磁盘恢复了 {len(session_buffer)} 个未推送 session")

    while True:
        try:
            last_check = load_state()
            now = datetime.now(timezone.utc)
            rules = load_rules()

            # Mobile entries are independent of ActivityWatch's five-minute
            # window and can be acknowledged while AW is temporarily offline.
            mobile_entries_changed = _process_mobile_inbox()
            if mobile_entries_changed:
                # Mobile entries bypass ActivityWatch's five-minute scan. Their
                # Notion confirmation should reach the desktop timeline now,
                # rather than waiting for the next normal cache refresh.
                _export_widget_cache(force=True)

            if (now - last_check).total_seconds() < 300:
                time.sleep(30)
                # 即使不满 5 分钟，也检查有没有该推的 session
                if len(session_buffer) > MAX_BUFFER_SIZE:
                    session_buffer = _drain_buffer(session_buffer, now, force=True, rules=rules)
                    _save_buffer_to_disk(session_buffer)
                continue

            print(f"\n[{datetime.now().strftime('%H:%M:%S')}] 扫描新活动 (缓冲: {len(session_buffer)} 个 session)...")

            # 限制单次查询窗口 ≤ 2 小时，防止 AW 对巨大窗口返回空
            gap_sec = (now - last_check).total_seconds()
            query_start = last_check
            query_end = now
            window_truncated = False
            if gap_sec > 7200:
                query_end = min(last_check + timedelta(hours=2), now)
                window_truncated = True
                start_label = query_start.astimezone().strftime('%m-%d %H:%M')
                end_label = query_end.astimezone().strftime('%m-%d %H:%M')
                print(f"  🔍 窗口 {gap_sec/60:.0f}min，补查 {start_label} → {end_label}")

            win_events, afk_events, _ = fetch_and_cut_events(query_start.isoformat(), query_end.isoformat())

            if win_events is None:
                print(f"  ⚠️ 无事件，AW 可能未就绪，{120}秒后重试")
                time.sleep(120)
                continue

            # AFK 事件仅用于裁剪窗口活跃时间，不单独记录
            # （aw-watcher-afk 的初始事件和重复事件不可靠）

            # ---------------- B. 处理窗口事件 → 喂入缓冲区 ----------------
            win_events.sort(key=lambda x: x['timestamp'])

            for event in win_events:
                app = event['data'].get('app', 'Unknown')
                title = event['data'].get('title', '')
                duration = event['duration']

                evt_start = datetime.fromisoformat(event['timestamp'].replace('Z', '+00:00'))
                evt_end = evt_start + timedelta(seconds=duration)

                if app in IGNORE_LIST or duration < 5 or not app or not app.strip():
                    continue

                context_name = extract_context_identifier(app, title, event['data'].get('url', ''))
                if not context_name:
                    continue

                # 显示名：Office/Notes 用清理后的短名，其他用 context_name
                _doc_apps = CONTAINER_APPS.get("office", []) + CONTAINER_APPS.get("notes", [])
                if any(context_name.startswith(app + ": ") for app in _doc_apps):
                    display_name = _clean_display_name(context_name)
                else:
                    display_name = context_name

                l1_cat, l2_proj = None, None
                is_auto = False
                context_key = context_name.lower()
                display_key = display_name.lower()
                found = rules.get(context_key)
                if not found and display_key != context_key:
                    found = rules.get(display_key)

                if found:
                    l1_cat, l2_proj = found
                    if "Uncategorized" in (l1_cat, l2_proj) or l2_proj == "Pending":
                        l1_cat, l2_proj = None, None  # 重新自动归类
                    elif "IGNORE" in (l1_cat, l2_proj):
                        continue  # IGNORE 规则 → 跳过

                if l1_cat is None:
                    # 自动归类（无弹窗），用户可在 Notion 中手动修改分类
                    is_auto = True  # 标记为自动归类，稍后推送收件箱
                    if context_name.startswith("Web: "):
                        domain = context_name.replace("Web: ", "")
                        l1_cat, l2_proj = "Web", domain
                    elif any(context_name.startswith(p) for p in SMART_WEB_DOMAINS.values()):
                        platform = next(p for p in SMART_WEB_DOMAINS.values()
                                        if context_name.startswith(p))
                        l1_cat, l2_proj = "AI", platform
                    elif "VSCode" in context_name:
                        l1_cat, l2_proj = "Coding", context_name.replace("VSCode: ", "")
                    elif any(context_name.startswith(app + ": ") for app in CONTAINER_APPS["editors"]):
                        l1_cat, l2_proj = "Coding", context_name
                    elif any(context_name.startswith(app + ": ") for app in CONTAINER_APPS["notes"]):
                        l1_cat, l2_proj = "Notes", _clean_display_name(context_name)
                    elif any(context_name.startswith(app + ": ") for app in CONTAINER_APPS["office"]):
                        l1_cat, l2_proj = "Docs", _clean_display_name(context_name)
                    else:
                        # 独立应用直接记录，用户后续在 Notion 归类
                        l1_cat, l2_proj = "Other", context_name
                else:
                    is_auto = False

                session_key = f"{context_name}|{l1_cat}|{l2_proj}"

                # 在缓冲区中找同 key 且间隔短的 session 缝合
                matched = False
                for sess in session_buffer:
                    if sess['key'] == session_key:
                        gap = (evt_start - sess['last_active']).total_seconds()
                        mg = _merge_gap_for(l1_cat)
                        if gap < mg:
                            sess['end'] = evt_end
                            sess['duration'] += duration
                            sess['last_active'] = evt_end
                            sess['is_auto'] = sess.get('is_auto', False) and is_auto
                            matched = True
                            break

                if not matched:
                    session_buffer.append({
                        "key": session_key, "name": display_name,
                        "context_key": context_key,
                        "category": l1_cat, "project": l2_proj,
                        "start": evt_start, "end": evt_end,
                        "duration": duration, "last_active": evt_end,
                        "is_auto": is_auto
                    })

            # ---------------- C. 排水：推送稳定/超长的 session ----------------
            session_buffer = _drain_buffer(session_buffer, now, rules=rules)
            _save_buffer_to_disk(session_buffer)

            save_state(query_end)

            # 每 30 分钟从 Notion 同步规则（自动学习你手动改的分类 + 收件箱分类）
            global _RULES_SYNC_LAST, _INBOX_CACHE_LOADED
            if _RULES_SYNC_LAST is None or (now - _RULES_SYNC_LAST).total_seconds() >= 1800:
                # 1. 先从收件箱读取用户最新分类（优先级高于主表自动学习）
                _INBOX_CACHE_LOADED = False  # 强制刷新，确保读到最新分类
                if _inbox_sync_rules(rules):
                    save_rules(rules)
                    print("从收件箱更新了分类规则")
                # 2. 再从主表学习（不覆盖收件箱已设的规则）
                try:
                    cmd_sync_rules_from_notion_preserve_inbox(rules)
                except Exception:
                    pass
                _RULES_SYNC_LAST = now

            # 每次扫描后刷新 widget 数据（含缓冲区未推送条目）
            try:
                _export_widget_cache(session_buffer)
            except Exception:
                pass

            time.sleep(30)

        except Exception as e:
            print(f"内部错误: {e}")
            time.sleep(60)

def cmd_list_rules():
    rules = load_rules()
    if not rules:
        print("暂无分类规则。")
        return
    active = {k: v for k, v in rules.items() if v[0] not in ("IGNORE",)}
    ignored = {k: v for k, v in rules.items() if v[0] == "IGNORE"}
    print(f"=== 活跃规则 ({len(active)} 条) ===")
    for ctx, (cat, proj) in sorted(active.items()):
        print(f"  {ctx}  →  {cat} / {proj}")
    if ignored:
        print(f"\n=== 已忽略 ({len(ignored)} 条) ===")
        for ctx, _ in sorted(ignored.items()):
            print(f"  {ctx}")

def cmd_delete_rule(pattern):
    rules = load_rules()
    pattern = pattern.lower()
    matched = [k for k in rules if pattern in k]
    if not matched:
        print(f"没有匹配 '{pattern}' 的规则。")
        return
    for k in matched:
        print(f"已删除: {k} → {rules[k]}")
        del rules[k]
    save_rules(rules)

def cmd_sync_rules_from_notion_preserve_inbox(rules):
    """从 Notion 主数据库提取分类，更新 rules.json。
    不覆盖已在收件箱中「已分类」的条目（用户手动分类优先）。"""
    # 收集收件箱中已分类的 context_key，保护它们不被覆盖
    inbox_keys = {k for k, v in _INBOX_CACHE.items()
                  if v.get("status") in ("已分类", "已同步") and v.get("cat") and v.get("proj")}

    url = f"https://api.notion.com/v1/databases/{DATABASE_ID}/query"
    headers = {"Authorization": f"Bearer {NOTION_API_KEY}", "Content-Type": "application/json", "Notion-Version": "2022-06-28"}
    body = {"sorts": [{"property": "Time", "direction": "descending"}], "page_size": 100}

    context_rules = {}
    has_more = True
    while has_more:
        r = requests.post(url, headers=headers, json=body, timeout=15)
        if r.status_code != 200:
            print(f"查询失败: {r.status_code}")
            return
        data = r.json()
        for page in data.get("results", []):
            props = page.get("properties", {})
            name = _get_title(props.get("App/Task", {}))
            cat = _get_select(props.get("Category", {}))
            proj = _get_select(props.get("Project", {}))
            key = name.lower() if name else ""
            # 跳过收件箱已分类的条目（用户手动分类优先）
            if key in inbox_keys:
                continue
            if name and cat and cat not in ("IGNORE",) and proj not in ("IGNORE", "Pending") and "Uncategorized" not in (cat, proj) and key not in context_rules:
                context_rules[key] = [cat, proj]
        has_more = data.get("has_more", False)
        if has_more:
            body["start_cursor"] = data.get("next_cursor")

    for k, v in context_rules.items():
        if k not in inbox_keys:
            rules[k] = v
    print(f"从 Notion 同步了 {len(context_rules)} 条规则")

def cmd_sync_rules_from_notion():
    """从 Notion 数据库中提取每个 context 最新的分类，更新 rules.json。"""
    url = f"https://api.notion.com/v1/databases/{DATABASE_ID}/query"
    headers = {"Authorization": f"Bearer {NOTION_API_KEY}", "Content-Type": "application/json", "Notion-Version": "2022-06-28"}
    body = {"sorts": [{"property": "Time", "direction": "descending"}], "page_size": 100}

    context_rules = {}
    has_more = True
    while has_more:
        r = requests.post(url, headers=headers, json=body, timeout=15)
        if r.status_code != 200:
            print(f"查询失败: {r.status_code}")
            return
        data = r.json()
        for page in data.get("results", []):
            props = page.get("properties", {})
            name = _get_title(props.get("App/Task", {}))
            cat = _get_select(props.get("Category", {}))
            proj = _get_select(props.get("Project", {}))
            if name and cat and cat not in ("IGNORE",) and proj not in ("IGNORE", "Pending") and "Uncategorized" not in (cat, proj) and name.lower() not in context_rules:
                context_rules[name.lower()] = [cat, proj]
        has_more = data.get("has_more", False)
        if has_more:
            body["start_cursor"] = data.get("next_cursor")

    # 合并到现有规则（保留 IGNORE 条目和未出现的规则）
    rules = load_rules()
    for k, v in context_rules.items():
        rules[k] = v
    save_rules(rules)
    print(f"从 Notion 同步了 {len(context_rules)} 条规则")

def _get_title(prop):
    title = prop.get("title", [])
    return title[0].get("plain_text", "") if title else ""

def _get_select(prop):
    sel = prop.get("select")
    return sel.get("name", "") if sel else ""

def cmd_set_rule(context, category, project):
    rules = load_rules()
    rules[context.lower()] = [category.strip(), project.strip()]
    save_rules(rules)
    print(f"已更新: {context} → {category} / {project}")

def cmd_delete_from_notion(keyword):
    """归档 Notion 中匹配关键词的条目（关键词匹配 App/Task 标题）。"""
    url = f"https://api.notion.com/v1/databases/{DATABASE_ID}/query"
    headers = {"Authorization": f"Bearer {NOTION_API_KEY}", "Content-Type": "application/json", "Notion-Version": "2022-06-28"}
    body = {"page_size": 100}
    keyword_lower = keyword.lower()
    archived = 0
    has_more = True
    while has_more:
        resp = requests.post(url, headers=headers, json=body, timeout=15)
        if resp.status_code != 200:
            print(f"查询失败: {resp.status_code}")
            return
        data = resp.json()
        for page in data.get("results", []):
            props = page.get("properties", {})
            name = _get_title(props.get("App/Task", {}))
            if keyword_lower in name.lower():
                del_resp = requests.patch(
                    f"https://api.notion.com/v1/pages/{page['id']}",
                    headers=headers,
                    json={"archived": True, "properties": {}},
                    timeout=10)
                if del_resp.status_code == 200:
                    print(f"  已归档: {name}")
                    archived += 1
        has_more = data.get("has_more", False)
        if has_more:
            body["start_cursor"] = data.get("next_cursor")
    print(f"共归档 {archived} 条匹配「{keyword}」的记录。")
    if archived > 0:
        print("提示：下次 widget 刷新后桌面即消失。")


if __name__ == "__main__":
    import sys
    sys.stdout.reconfigure(line_buffering=True)  # launchd 后台模式实时写日志
    if len(sys.argv) > 1:
        cmd = sys.argv[1]
        if cmd == "--list-rules":
            cmd_list_rules()
        elif cmd == "--delete-rule" and len(sys.argv) >= 3:
            cmd_delete_rule(sys.argv[2])
        elif cmd == "--set-rule" and len(sys.argv) >= 5:
            cmd_set_rule(sys.argv[2], sys.argv[3], sys.argv[4])
        elif cmd == "--delete-from-notion" and len(sys.argv) >= 3:
            cmd_delete_from_notion(sys.argv[2])
        elif cmd == "--test-push" and len(sys.argv) >= 5:
            from datetime import datetime, timezone
            now = datetime.now(timezone.utc)
            push_to_notion(sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]), now, now)
        elif cmd == "--sync-rules-from-notion":
            cmd_sync_rules_from_notion()
        else:
            print("用法:")
            print("  uv run aw_sync.py                     # 启动后台守护")
            print("  uv run aw_sync.py --list-rules        # 列出所有规则")
            print("  uv run aw_sync.py --delete-rule <关键词> # 删除匹配的规则")
            print("  uv run aw_sync.py --set-rule <上下文> <大类> <项目>  # 添加/修改规则")
            print("  uv run aw_sync.py --delete-from-notion <关键词>  # 归档 Notion 匹配条目")
            print("  uv run aw_sync.py --sync-rules-from-notion  # 从 Notion 同步规则")
            print("  uv run aw_sync.py --test-push <名> <类> <项> <分钟>  # 测试推送")
    else:
        daemon_loop()
