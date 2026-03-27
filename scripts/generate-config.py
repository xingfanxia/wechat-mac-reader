#!/usr/bin/env python3
"""Generate chatlog-bot config.yaml from wechat_keys.json.

Converts per-DB keys extracted by wechat-db-decrypt-macos into the
derived_key_map format chatlog-bot expects.

Usage:
    python3 generate-config.py wechat_keys.json data/config.yaml
"""

import json
import os
import glob
import subprocess
import sys

try:
    import yaml
except ImportError:
    print("PyYAML not installed. Installing...")
    subprocess.check_call([sys.executable, "-m", "pip", "install", "pyyaml", "-q"])
    import yaml


def find_wechat_data_dir():
    """Auto-detect WeChat data directory."""
    base = os.path.expanduser(
        "~/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files"
    )
    candidates = glob.glob(os.path.join(base, "wxid_*"))
    if not candidates:
        raise FileNotFoundError(f"No WeChat data directory found under {base}")
    best = max(candidates, key=lambda d: os.path.getmtime(
        os.path.join(d, "db_storage")) if os.path.exists(os.path.join(d, "db_storage")) else 0
    )
    return best


def main():
    if len(sys.argv) < 3:
        print(f"Usage: {sys.argv[0]} <wechat_keys.json> <output_config.yaml>")
        sys.exit(1)

    keys_file = sys.argv[1]
    config_file = sys.argv[2]

    keys = json.load(open(keys_file))

    derived = {}
    for k, v in keys.items():
        if isinstance(v, str):
            derived[f"db_storage/{k}"] = v

    print(f"  Mapped {len(derived)} database keys")

    data_dir = find_wechat_data_dir()
    wxid = os.path.basename(data_dir)
    print(f"  WeChat account: {wxid}")
    print(f"  Data directory: {data_dir}")

    config = {
        "base_work_dir": "./data",
        "http_enabled": True,
        "http_addr": "127.0.0.1:5030",
        "auto_decrypt": True,
        "save_decrypted_media": True,
        "last_account": wxid,
        "accounts": {
            wxid: {
                "account": wxid,
                "platform": "darwin",
                "version": 4,
                "data_dir": data_dir,
                "derived_key_map": derived,
            }
        },
    }

    os.makedirs(os.path.dirname(config_file), exist_ok=True)
    with open(config_file, "w") as f:
        yaml.dump(config, f, default_flow_style=False, allow_unicode=True)

    print(f"  Config written to {config_file}")


if __name__ == "__main__":
    main()
