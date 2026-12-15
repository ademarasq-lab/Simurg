#!/usr/bin/env bash
set -euo pipefail
set +o history
umask 077

TOUCH_POLICY="${SIMURG_TOUCH_POLICY:-fixed}"
RAM_DIR="$(mktemp -d /dev/shm/simurg_yk.XXXXXXXX)"
ED_PEM="${RAM_DIR}/founder_ed25519.pem"
X_PEM="${RAM_DIR}/founder_x25519.pem"

cleanup() {
  set +e
  if [[ -d "${RAM_DIR}" ]]; then
    find "${RAM_DIR}" -type f -exec shred -uz -n 2 {} + 2>/dev/null || rm -rf "${RAM_DIR}"
    rm -rf "${RAM_DIR}"
  fi
}
trap cleanup EXIT INT TERM

detect_dec_slot() {
  if ykman openpgp keys set-touch --help 2>&1 | grep -q "dec"; then
    echo "dec"
  else
    echo "enc"
  fi
}
DEC_SLOT="$(detect_dec_slot)"

write_rfc8410_pkcs8_pem() {
  local algo="$1" out_path="$2" raw_hex="$3"
  printf '%s' "${raw_hex}" | python3 - "${algo}" "${out_path}" <<'PYEOF'
import base64, os, sys
algo, out_path = sys.argv[1], sys.argv[2]
raw_hex = sys.stdin.read().strip().lower()
if len(raw_hex) != 64:
    raise SystemExit("64 hex bekleniyor")
seed = bytes.fromhex(raw_hex)
prefixes = {
    "ed25519": bytes.fromhex("302e020100300506032b657004220420"),
    "x25519":  bytes.fromhex("302e020100300506032b656e04220420"),
}
der = prefixes[algo] + seed
b64 = base64.encodebytes(der).decode("ascii").strip()
pem = f"-----BEGIN PRIVATE KEY-----\n{b64}\n-----END PRIVATE KEY-----\n"
fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w", encoding="ascii") as f:
    f.write(pem)
PYEOF
}

read -r -s -p "ED25519_SEED_HEX (64 hex): " ED_HEX; echo ""
read -r -s -p "X25519_PRIV_HEX  (64 hex): " X_HEX; echo ""
read -r -s -p "Yeni OpenPGP Admin PIN: " ADMIN_PIN; echo ""
read -r -s -p "Yeni OpenPGP User PIN : " USER_PIN; echo ""

write_rfc8410_pkcs8_pem "ed25519" "${ED_PEM}" "${ED_HEX}"
write_rfc8410_pkcs8_pem "x25519"  "${X_PEM}"  "${X_HEX}"

for label in "YK-PRIMARY" "YK-STANDBY"; do
  echo "[${label}] YubiKey'i takin ve Enter'a basin..."
  read -r
  gpgconf --kill scdaemon 2>/dev/null || true
  serial="$(ykman list --serials | head -n 1)"
  ykman --device "${serial}" openpgp reset -f
  ykman --device "${serial}" openpgp access change-admin-pin -a 12345678 -n "${ADMIN_PIN}"
  ykman --device "${serial}" openpgp access change-pin -P 123456 -n "${USER_PIN}"
  ykman --device "${serial}" openpgp access set-retries -a "${ADMIN_PIN}" -f 3 3 3
  ykman --device "${serial}" openpgp access set-signature-policy -a "${ADMIN_PIN}" always
  ykman --device "${serial}" openpgp keys import -a "${ADMIN_PIN}" -F PEM sig "${ED_PEM}"
  ykman --device "${serial}" openpgp keys import -a "${ADMIN_PIN}" -F PEM "${DEC_SLOT}" "${X_PEM}"
  ykman --device "${serial}" openpgp keys set-touch -a "${ADMIN_PIN}" -f sig "${TOUCH_POLICY}"
  ykman --device "${serial}" openpgp keys set-touch -a "${ADMIN_PIN}" -f "${DEC_SLOT}" "${TOUCH_POLICY}"
  ykman --device "${serial}" openpgp info
done
