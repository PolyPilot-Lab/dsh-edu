#!/bin/zsh -f
emulate -L zsh
unsetopt XTRACE VERBOSE ALLEXPORT
set -eu -o pipefail
umask 077
cd "${0:A:h}/.."
unset NODE_OPTIONS NODE_DEBUG NODE_TLS_REJECT_UNAUTHORIZED SSLKEYLOGFILE
export PATH="$HOME/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/bin:$HOME/.cache/codex-runtimes/codex-primary-runtime/dependencies/bin/fallback:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
print 'PolyPilot 课堂   /   DSH Web × OpenDesign Router'
print 'DeepSeek V4.1 Flash。仅测试合成的灰度直方图题目和追问，最多 5 次推理，使用个人 OpenDesign 额度。'
print 'AMR 密钥仅发往 https://amr-link.open-design.ai/v1 。密钥不保存，不写入 DSH。'
[[ -t 0 && -r dist/dsh-polypilot-edu-0.1.0.tgz ]] || { print '请先按 README 打包插件，并在本机终端启动。'; exit 1; }
unset PP_TRANSIENT
trap 'unset PP_TRANSIENT' EXIT
read -rs 'PP_TRANSIENT?请粘贴 OpenDesign Router API Key 并按回车（隐藏输入，空白退出）> '
print
[[ -n "$PP_TRANSIENT" ]] || exit 0
builtin print -rn -- "$PP_TRANSIENT" | node scripts/opendesign.mjs
