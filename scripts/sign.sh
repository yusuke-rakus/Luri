# Sourced only by the install action.
name="LURI Local Signing"
keychain="$HOME/Library/Keychains/login.keychain-db"

fingerprints() {
  /usr/bin/security find-certificate -a -Z -c "$name" "$keychain" |
    awk '/^SHA-1 hash:/ {print $3}'
}

create_identity() (
  umask 077
  work=$(mktemp -d "${TMPDIR:-/tmp}/luri-sign.XXXXXXXX")
  trap 'rm -rf -- "$work"' EXIT
  cat > "$work/openssl.cnf" <<CONFIG
[req]
prompt = no
distinguished_name = subject
x509_extensions = signing
[subject]
CN = $name
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG
  /usr/bin/openssl req -newkey rsa:3072 -nodes -x509 -sha256 -days 3650 \
    -config "$work/openssl.cnf" -keyout "$work/key.pem" -out "$work/cert.pem"
  cat "$work/cert.pem" "$work/key.pem" > "$work/identity.pem"
  /usr/bin/security import "$work/identity.pem" -f pemseq -k "$keychain" -x -T /usr/bin/codesign
)

verify() {
  /usr/bin/codesign --verify --strict -R="$requirement" "$1"
  local dr
  dr=$(/usr/bin/codesign -d -r- "$1" 2>/dev/null)
  [[ "$dr" == "designated => $requirement" ]] || { echo "DR が一致しません。" >&2; exit 1; }
}

identity=$(fingerprints)
if [[ -z "$identity" && "$token" == new ]]; then
  create_identity
  identity=$(fingerprints)
fi
[[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || { echo "LURI 専用証明書がないか、重複しています。" >&2; exit 1; }
requirement="identifier \"$identifier\" and certificate leaf = H\"$identity\""
requirement=$(/usr/bin/csreq -r="$requirement" -t)
if [[ "$token" != new ]]; then verify "$target"; fi
/usr/bin/codesign --force --sign "$identity" --keychain "$keychain" --timestamp=none \
  -r="designated => $requirement" "$app" || { echo "専用の秘密鍵による署名に失敗しました。" >&2; exit 1; }
verify "$app"
if [[ "$token" != new ]]; then verify "$target"; fi
