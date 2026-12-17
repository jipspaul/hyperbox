#!/usr/bin/env bash
# Signs one Windows file in place (Authenticode, SHA-256, with a timestamp, so the signature stays
# valid after the certificate ends). build.sh gives it to vpk as its sign command, for each file
# vpk signs: the app's executables and DLLs, Update.exe and Setup.exe.
# WINDOWS_SIGN_PFX names the certificate and key (PKCS #12); WINDOWS_SIGN_PASSWORD_FILE the file
# that holds its password.
set -euo pipefail
file=$1
osslsigncode sign -pkcs12 "$WINDOWS_SIGN_PFX" -readpass "$WINDOWS_SIGN_PASSWORD_FILE" \
  -h sha256 -n Hyperbox -i https://hyperbox.email -t http://timestamp.digicert.com \
  -in "$file" -out "$file.signed" >/dev/null
mv -f "$file.signed" "$file"
