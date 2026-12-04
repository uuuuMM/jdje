#!/usr/bin/env bash
# HMCL offline account setup
# - Adds an offline account to user-accounts.json
# - Sets enableOfflineAccount=true in user-settings.json
# - Backs up both files first, refuses to run while HMCL is open
# Usage: ./hmcl-offline-account.sh [username]
#        (if no username is given, it asks for one)
set -euo pipefail

HMCL_HOME="${HMCL_USER_HOME:-$HOME/.local/share/hmcl}"
CONFIG_DIR="$HMCL_HOME/config"
ACCOUNTS_FILE="$CONFIG_DIR/user-accounts.json"
SETTINGS_FILE="$CONFIG_DIR/user-settings.json"
TS="$(date +%Y%m%d-%H%M%S)"

# 1. Refuse while HMCL is running (it would overwrite the files on exit)
# NOTE: do NOT match the word "hmcl" alone - this script's own filename
# (hmcl-offline-account.sh) contains it, so pgrep -f "hmcl" always matches itself.
# Match only the real launcher processes instead.
HMCL_PIDS="$(pgrep -f 'hmcl-stable|/usr/share/java/hmcl|org.jackhuang.hmcl' || true)"
if [ -n "$HMCL_PIDS" ]; then
    echo "ERROR: HMCL is running (PIDs: $HMCL_PIDS). Close it completely first, then run this script again."
    exit 1
fi

# 2. Username (arg or prompt), validated like HMCL does: A-Z a-z 0-9 _ , max 16 chars
USERNAME="${1:-}"
if [ -z "$USERNAME" ]; then
    read -r -p "Offline username: " USERNAME
fi
if ! printf '%s' "$USERNAME" | grep -Eq '^[A-Za-z0-9_]{1,16}$'; then
    echo "ERROR: username must be 1-16 chars, only A-Z a-z 0-9 and _"
    exit 1
fi

mkdir -p "$CONFIG_DIR"

# 3. Compute IDs with Python (no extra deps)
#    accountID = "account:" + random UUID (HMCL TypedID format)
#    profileID = UUIDv3 (MD5) of "OfflinePlayer:<username>" (HMCL OfflineAccountFactory)
read -r ACCOUNT_ID PROFILE_ID <<EOF
$(python3 - "$USERNAME" <<'PY'
import hashlib, sys, uuid
username = sys.argv[1]
account_uuid = uuid.uuid4()
h = bytearray(hashlib.md5(("OfflinePlayer:" + username).encode("utf-8")).digest())
h[6] = (h[6] & 0x0F) | 0x30
h[8] = (h[8] & 0x3F) | 0x80
profile_uuid = uuid.UUID(bytes=bytes(h))
print(f"account:{account_uuid} {profile_uuid}")
PY
)
EOF

echo "Username : $USERNAME"
echo "accountID: $ACCOUNT_ID"
echo "profileID: $PROFILE_ID"

# 4. Backup existing files
for f in "$ACCOUNTS_FILE" "$SETTINGS_FILE"; do
    if [ -f "$f" ]; then
        cp "$f" "$f.bak.$TS"
        echo "Backup: $f.bak.$TS"
    fi
done

# 5. Write / merge the JSON files with Python (keeps existing entries/settings)
python3 - "$ACCOUNTS_FILE" "$SETTINGS_FILE" "$USERNAME" "$ACCOUNT_ID" "$PROFILE_ID" <<'PY'
import json, os, sys

accounts_file, settings_file, username, account_id, profile_id = sys.argv[1:6]

# --- user-accounts.json ---
accounts_data = {"$schema": "https://schemas.glavo.site/hmcl/accounts/1.0.0", "accounts": []}
if os.path.exists(accounts_file):
    with open(accounts_file, encoding="utf-8") as f:
        loaded = json.load(f)
    if isinstance(loaded, dict):
        accounts_data = loaded
accounts_data.setdefault("accounts", [])

for acc in accounts_data["accounts"]:
    if acc.get("profileName") == username and acc.get("type") == "offline":
        print(f"Offline account '{username}' already exists, keeping it.")
        break
else:
    accounts_data["accounts"].append({
        "type": "offline",
        "accountID": account_id,
        "profileName": username,
        "profileID": profile_id,
        "skin": None,
    })
    print(f"Added offline account '{username}'.")

with open(accounts_file, "w", encoding="utf-8") as f:
    json.dump(accounts_data, f, indent=2, ensure_ascii=False)
    f.write("\n")

# --- user-settings.json ---
settings_data = {"$schema": "https://schemas.glavo.site/hmcl/user-settings/1.0.0"}
if os.path.exists(settings_file):
    with open(settings_file, encoding="utf-8") as f:
        loaded = json.load(f)
    if isinstance(loaded, dict):
        settings_data = loaded
settings_data["enableOfflineAccount"] = True

with open(settings_file, "w", encoding="utf-8") as f:
    json.dump(settings_data, f, indent=2, ensure_ascii=False)
    f.write("\n")
print("Set enableOfflineAccount=true.")
PY

# 6. Verify both files are valid JSON
python3 -m json.tool "$ACCOUNTS_FILE" >/dev/null
python3 -m json.tool "$SETTINGS_FILE" >/dev/null
echo "JSON OK."

echo ""
echo "Done. Open HMCL - your offline account '$USERNAME' should be in the account list."
echo "Backups are next to the originals with .bak.$TS"
