# Lumi

macOS 桌面悬浮听写工具。说 **Lumi** 或 **Hey Lumi** 唤醒，用本地 Qwen3-ASR 把语音写入当前输入框。

![Lumi 从待机气泡展开为声纹，再弯成开口圆环](Lumi.png)

## 使用

1. 可以先点击输入框，也可以先说话、再点输入框。仅悬停鼠标不会获得输入焦点。
2. 说「Lumi」或点击气泡，等提示音结束再开始说话。检测到声音后，声纹会弯成圆弧。
3. 说「结束」「停下」「OK」或「done」停止。也可以再次点击气泡。静音约 10 秒自动结束本轮。
4. 右键气泡可暂停监听、粘贴或复制上次听写，也可退出。拖动气泡可移动位置。

**先说后写：** 唤醒时如果没有可用的输入框，或已有文字被选中，Lumi 会暂存听写内容。在听写过程中或结束后 60 秒内，点击支持的输入框放置光标即可补写。右键气泡可取消自动补写，也可复制上次听写。开始新一轮听写会清空上一轮暂存。

**微信及其他编辑器：** 如果无法识别微信输入框，Lumi 会尝试在每句定稿后调用微信的「粘贴」菜单。此模式只能确认窗口，不能区分聊天框和搜索框，请先点入正确位置。其他应用若未自动写入，可在听写结束后点入目标输入框，再右键气泡选择「粘贴上次听写到当前窗口」。

**实验版本。** 部分输入框支持滚动修正最近的草稿，其他输入框等定稿后再写入。跨应用输入和回改取决于目标应用的辅助功能支持，可能失败，尤其是网页和 Electron 编辑器。不会自动按回车发送。

## 从源码构建

开发环境：Apple Silicon Mac、Swift 6.1、Python 3.12。需要 Xcode Command Line Tools、带 pip 的 Python 3.12 和两个本地模型。仓库不包含模型权重、原始录音或预编译应用。

从 [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 获取对应模型，遵守各模型的许可条款。以下是开发时使用的目录名：

- 唤醒：`sherpa-onnx-kws-zipformer-zh-en-3M-2025-12-20`，需要 tokens.txt 和 chunk-16 版本的 encoder、decoder、joiner。
- 听写：`sherpa-onnx-qwen3-asr-0.6B-int8-2026-03-25`，需要 conv_frontend.onnx、encoder.int8.onnx、decoder.int8.onnx、tokenizer/。参见 [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR) 和 [ONNX 导出项目](https://github.com/Wasser1462/Qwen3-ASR-onnx)。

在仓库根目录执行，按实际位置修改前两行。以下命令用于全新安装，已有同名运行目录或应用请先备份。

```bash
export KWS_DIR="$HOME/Models/sherpa-onnx-kws-zipformer-zh-en-3M-2025-12-20"
ASR_DIR="$HOME/Models/sherpa-onnx-qwen3-asr-0.6B-int8-2026-03-25"
root="$HOME/Library/Application Support/QwenDictation"
mkdir -p "$root"
python3.12 -m pip install --target "$root" numpy==2.5.5 sherpa-onnx==2.0.4
ln -s "$(python3.12 -c 'import sys; print(sys.executable)')" "$root/python"
ln -s "$ASR_DIR" "$root/model"
bash build.sh
open "$HOME/Applications/Lumi.app"
```

默认用 macOS 的 `say` 在本机生成提示音，也可在构建前将自备提示音放在仓库根目录，命名为 `lumi.aiff`。构建脚本会覆盖目标应用，可设置 `LUMI_APP` 指定其他输出路径。

## 更换唤醒提示音

将自己的短音频保存为 `~/Library/Application Support/QwenDictation/Lumi.wav`，时长不超过 0.65 秒。下次唤醒即生效，无需重新构建或重启。删除文件、时长超限或无法读取时，Lumi 使用应用内的默认提示音。自定义音频仅保存在本机。

## 停止提示音

说停止词或点击气泡结束听写时，Lumi 播放内置的 B 版「嗯嗯」（`Lumi-stop.wav`，合成音）。静音超时不播放。可将不超过 0.65 秒的自定义音频保存为 `~/Library/Application Support/QwenDictation/Lumi-stop.wav`，下次停止时生效。删除本地文件即可恢复内置音效。

## 权限与隐私

- **麦克风**：开启唤醒监听时持续采集，待机使用本地关键词检测，唤醒后才开始听写。暂停监听或退出可停止采集。
- **辅助功能**：在「系统设置 → 隐私与安全性 → 辅助功能」中允许 Lumi，用于定位输入框、检查草稿和输入文字。使用本地临时签名，重新构建后可能需要移除旧授权并重新添加应用。
- 语音识别在本机运行。应用可能临时使用系统剪贴板，并尝试恢复原内容；剪贴板历史工具可能保留听写文字。不要在敏感输入框中使用。

## 调整停顿

可选：在 `~/Library/Application Support/QwenDictation/lumi-timing.json` 中设置毫秒数，下次唤醒生效。触发识别的时间不包括模型推理时间。

```json
{"pause_ms":260,"final_ms":1100}
```
