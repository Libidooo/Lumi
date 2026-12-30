set -eu
cd "$(dirname "$0")"
p="${LUMI_APP:-$HOME/Applications/Lumi.app}/Contents"
mkdir -p "$p/MacOS"
cat > "$p/Info.plist" <<'EOF'
<plist version="1.0"><dict><key>NSMicrophoneUsageDescription</key><string>本机监听 Lumi 或 Hey Lumi，仅唤醒后将语音转为文字。</string><key>CFBundleIdentifier</key><string>io.github.Libidooo.Lumi</string><key>CFBundleName</key><string>Lumi</string><key>CFBundleExecutable</key><string>Lumi</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
EOF
mkdir -p "$p/Resources/kws"
cp engine.py Lumi-stop.wav "$p/Resources/"
if [[ -f lumi.aiff ]]; then cp lumi.aiff "$p/Resources/"; else say -o "$p/Resources/lumi.aiff" "Lumi!"; fi
cp kws/{lumi.txt,stop.txt} "$p/Resources/kws/"
cp "${KWS_DIR:-kws}"/{tokens.txt,encoder*chunk-16-*.int8.onnx,joiner*chunk-16-*.int8.onnx,decoder*chunk-16-*.onnx} "$p/Resources/kws/"
swiftc main.swift Listener.swift -o "$p/MacOS/Lumi"
codesign -fs - "$p/.."
"$p/MacOS/Lumi" --preview
