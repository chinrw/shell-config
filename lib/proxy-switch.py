import argparse
import datetime
import fcntl
import getpass
import json
import os
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request

import yaml

API_BASE = os.environ.get("MIHOMO_API", "http://127.0.0.1:9090").rstrip("/")
BASE_CONFIG = "@baseConfig@"
SECRET_PATH = "@secretPath@"
PROVIDER_PATH = "@providerPath@"
PROVIDER_MODE = int("@providerMode@", 8)
FZF_BIN = "@fzfBin@"
TEST_URL = "https://www.gstatic.com/generate_204"
SUB_USER_AGENT = "clash.meta"

# Bypass http_proxy/https_proxy for local controller calls and direct subscription fetches.
_DIRECT_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def api_request(method, path, payload=None, timeout=10):
    with open(SECRET_PATH, "r", encoding="utf-8") as f:
        secret = f.read().strip()
    headers = {"Authorization": f"Bearer {secret}"}
    data = None
    if payload is not None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(
        f"{API_BASE}{path}", data=data, headers=headers, method=method
    )
    with _DIRECT_OPENER.open(req, timeout=timeout) as resp:
        raw = resp.read()
        return json.loads(raw.decode("utf-8")) if raw else None


def get_proxy(name):
    return api_request("GET", f"/proxies/{urllib.parse.quote(name, safe='')}")


def select_proxy(group, target):
    api_request(
        "PUT",
        f"/proxies/{urllib.parse.quote(group, safe='')}",
        {"name": target},
    )


def get_sub_nodes():
    return api_request("GET", "/providers/proxies/sub").get("proxies") or []


def latest_delay(proxy_info):
    history = proxy_info.get("history") or []
    delay = history[-1].get("delay") if history else None
    return delay if isinstance(delay, int) and delay > 0 else None


def cmd_status(_args):
    selected = get_proxy("EGRESS").get("now", "")
    nodes = get_sub_nodes()
    nodes_by_name = {n["name"]: n for n in nodes if n.get("name")}

    effective = ""
    delay = None
    if selected in ("CLASH-AUTO", "CLASH-NODE"):
        effective = get_proxy(selected).get("now", "")
        if effective in nodes_by_name:
            delay = latest_delay(nodes_by_name[effective])

    mtime = "missing"
    if os.path.exists(PROVIDER_PATH):
        ts = datetime.datetime.fromtimestamp(os.path.getmtime(PROVIDER_PATH))
        mtime = ts.strftime("%Y-%m-%d %H:%M:%S")

    print(f"egress:    {selected}")
    if effective:
        suffix = f" ({delay}ms)" if delay is not None else ""
        print(f"node:      {effective}{suffix}")
    print(f"provider:  {len(nodes)} nodes (updated {mtime})")
    return 0


def cmd_xray(_args):
    select_proxy("EGRESS", "XRAY")
    print("EGRESS -> XRAY (applies to new connections)")
    return 0


def cmd_clash(_args):
    if not get_sub_nodes():
        print("No Clash nodes loaded; run 'proxy-switch update' first.", file=sys.stderr)
        return 1
    select_proxy("EGRESS", "CLASH-AUTO")
    now = get_proxy("CLASH-AUTO").get("now", "pending")
    print(f"EGRESS -> CLASH-AUTO (node: {now})")
    return 0


def cmd_pick(args):
    nodes = get_sub_nodes()
    if not nodes:
        print("No Clash nodes loaded; run 'proxy-switch update' first.", file=sys.stderr)
        return 1

    if args.test:
        query = urllib.parse.urlencode({"url": TEST_URL, "timeout": "5000"})
        api_request("GET", f"/group/CLASH-NODE/delay?{query}", timeout=15)
        nodes = get_sub_nodes()

    rows = []
    for node in nodes:
        name = node.get("name")
        if not name:
            continue
        delay = latest_delay(node)
        key = (0, delay, name) if delay is not None else (1, 0, name)
        label = f"{delay:>4d}ms" if delay is not None else "  ----"
        rows.append((key, f"{label}\t{name}"))
    rows.sort(key=lambda item: item[0])

    proc = subprocess.run(
        [FZF_BIN, "--prompt=CLASH-NODE > ", "--delimiter=\t", "--with-nth=1,2"],
        input="\n".join(line for _, line in rows) + "\n",
        text=True,
        capture_output=True,
    )
    if proc.returncode in (1, 130):
        return 0
    if proc.returncode != 0:
        print(f"fzf failed: {proc.stderr.strip() or proc.returncode}", file=sys.stderr)
        return 1

    chosen = proc.stdout.rstrip("\n").split("\t", 1)[-1]
    if not chosen:
        return 0
    select_proxy("CLASH-NODE", chosen)
    select_proxy("EGRESS", "CLASH-NODE")
    print(f"EGRESS -> CLASH-NODE ({chosen})")
    return 0


def atomic_write(path, content, mode):
    parent = os.path.dirname(path)
    os.makedirs(parent, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".sub-", dir=parent)
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "wb") as f:
            f.write(content)
        os.replace(tmp_path, path)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise


def node_dns_policy(subscription):
    servers = {node.get("server") for node in subscription["proxies"]}
    dns = subscription.get("dns") or {}
    policy = dns.get("nameserver-policy") or {}
    return {name: resolver for name, resolver in policy.items() if name in servers}


def render_config(base_path, policy):
    with open(base_path, encoding="utf-8") as base:
        config = yaml.safe_load(base)
    if policy:
        config["dns"]["proxy-server-nameserver-policy"] = policy
    return yaml.safe_dump(config, sort_keys=False, allow_unicode=True)


def cmd_render(args):
    with open(PROVIDER_PATH, "rb") as provider:
        policy = node_dns_policy(yaml.safe_load(provider))
    config = render_config(args.base, policy)
    atomic_write(args.output, config.encode(), 0o600)
    return 0


def cmd_update(_args):
    url = (
        getpass.getpass("Subscription URL (hidden): ").strip()
        if sys.stdin.isatty()
        else sys.stdin.readline().strip()
    )
    if not url.startswith(("http://", "https://")):
        print("Error: expected an http:// or https:// URL.", file=sys.stderr)
        return 1

    req = urllib.request.Request(url, headers={"User-Agent": SUB_USER_AGENT})
    with _DIRECT_OPENER.open(req, timeout=20) as resp:
        raw = resp.read()

    parsed = yaml.safe_load(raw.decode("utf-8"))
    proxies = parsed.get("proxies") if isinstance(parsed, dict) else None
    if not isinstance(proxies, list) or not proxies or not all(isinstance(p, dict) for p in proxies):
        print("Error: response does not contain a non-empty proxies list.", file=sys.stderr)
        return 1

    policy = node_dns_policy(parsed)
    # Serialize replacement and reload so a failed update restores its own predecessor.
    lock = os.open(os.path.dirname(PROVIDER_PATH), os.O_RDONLY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with open(PROVIDER_PATH, "rb") as provider:
            previous = provider.read()
        policy_changed = policy != node_dns_policy(yaml.safe_load(previous))
        if policy_changed:
            config = render_config(BASE_CONFIG, policy)
        atomic_write(PROVIDER_PATH, raw, PROVIDER_MODE)
        try:
            if policy_changed:
                api_request("PUT", "/configs", {"payload": config}, timeout=30)
            else:
                api_request("PUT", "/providers/proxies/sub", timeout=20)
        except Exception:
            atomic_write(PROVIDER_PATH, previous, PROVIDER_MODE)
            raise
    finally:
        os.close(lock)
    print(f"Updated {PROVIDER_PATH} ({len(proxies)} nodes) and reloaded mihomo.")
    return 0


def cmd_reset(_args):
    if get_proxy("EGRESS").get("now") != "XRAY":
        select_proxy("EGRESS", "XRAY")
        print("Reset EGRESS -> XRAY")
    else:
        print("EGRESS already XRAY")
    return 0


def main():
    parser = argparse.ArgumentParser(prog="proxy-switch")
    sub = parser.add_subparsers(dest="command")
    sub.add_parser("status", help="Show active egress and provider info")
    sub.add_parser("xray", help="Switch EGRESS to XRAY")
    sub.add_parser("clash", help="Switch EGRESS to CLASH-AUTO")
    p_pick = sub.add_parser("pick", help="Select a Clash node with fzf")
    p_pick.add_argument("--test", action="store_true", help="Test latency first")
    sub.add_parser("update", help="Fetch ephemeral subscription URL into sub.yaml")
    sub.add_parser("reset", help="Reset EGRESS to XRAY")

    render = sub.add_parser("render-config", help="Prepare the mihomo startup configuration")
    render.add_argument("base")
    render.add_argument("output")

    args = parser.parse_args()
    handlers = {
        None: cmd_status,
        "status": cmd_status,
        "xray": cmd_xray,
        "clash": cmd_clash,
        "pick": cmd_pick,
        "update": cmd_update,
        "reset": cmd_reset,
        "render-config": cmd_render,
    }
    try:
        return handlers[args.command](args)
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace").strip()
        print(f"HTTP {exc.code}: {body}", file=sys.stderr)
        return 1
    except (urllib.error.URLError, yaml.YAMLError, UnicodeDecodeError, OSError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
