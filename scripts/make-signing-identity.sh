#!/bin/bash
# Rıhtım için kalıcı imza kimliği ("Rihtim Imza") oluşturur. Bunu SEN çalıştırırsın, bir kez.
# Neden: imzasız (ad-hoc) her yeni sürümde macOS Masaüstü/Takvim iznini yeniden sorar.
# Sabit bir imzayla izin bir kez verilir, güncellemelerde kalır.
# Ne yapar: giriş Anahtar Zinciri'ne yalnızca kod imzalamaya yarayan, kendinden imzalı bir
# sertifika ekler ve onu kod imzalama için güvenilir yapar (macOS bir kez parolanı sorar).
# Geri almak: Anahtar Zinciri Erişimi → "Rihtim Imza" sertifikasını ve anahtarını sil.
set -euo pipefail
NAME="Rihtim Imza"
KC="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "✓ \"$NAME\" zaten var, bir şey yapmaya gerek yok."
    exit 0
fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cfg" <<CFG
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CFG

echo "▸ Sertifika oluşturuluyor"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cfg" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS=$(uuidgen)
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
    -passout pass:"$PASS" -out "$TMP/id.p12"

echo "▸ Anahtar Zinciri'ne ekleniyor"
security import "$TMP/id.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "▸ Kod imzalama için güvenilir yapılıyor (macOS parolanı soracak)"
security add-trusted-cert -r trustRoot -p codeSign -k "$KC" "$TMP/cert.pem"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "✓ Hazır. Bundan sonraki Rıhtım sürümleri \"$NAME\" ile imzalanır."
    echo "  İlk derlemede macOS 'codesign anahtara erişmek istiyor' derse: Her Zaman İzin Ver."
else
    echo "✗ Kimlik görünmüyor. Anahtar Zinciri Erişimi'nde \"$NAME\" sertifikasını kontrol et."
    exit 1
fi
