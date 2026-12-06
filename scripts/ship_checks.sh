#!/usr/bin/env bash
# 本仓库合并前在 Mac 本机跑的检查（pr-flow 技能装的，按本仓库改）。
# 每项用：run "名字" 命令…   ——输出「RESULT ✅/❌ 名字」给 ship_pr.sh 汇总。
# 环境变量：CHANGED=改动文件列表（一行一个）；BASE=origin/默认分支；SHIP_FULL=1 时跑全套。
# 原则：只放机器能判对错的检查；一个 PR 的检查尽量 2 分钟内跑完，慢的放到 SHIP_FULL。
set -u
cd "$(git rev-parse --show-toplevel)"
run() { local n=$1; shift; echo "== ${n}"; if "$@"; then echo "RESULT ✅ ${n}"; else echo "RESULT ❌ ${n}"; fi; }
has() { grep -qE "$1" <<<"$CHANGED"; }
files() { grep -E "$1" <<<"$CHANGED" | while IFS= read -r f; do [[ -f $f ]] && printf '%s\n' "$f"; done; }

# ---- 通用检查（所有仓库都有）----
run "无冲突标记/行尾空白" git diff --check "${BASE}...HEAD"
if has '\.(sh|bash)$|(^|/)\.githooks/'; then
  run "shell 语法 + 变量紧跟中文要加花括号" bash -c '
    bad=0
    while IFS= read -r f; do
      bash -n "$f" || bad=1
      if LC_ALL=C grep -nE "\\\$[A-Za-z_][A-Za-z0-9_]*[^ -~[:space:]]" "$f"; then echo "↑ ${f}：变量后面紧跟中文时要写成 \${var} 形式（Mac bash 3.2 会把中文读进变量名）"; bad=1; fi
    done < <(grep -E "\.(sh|bash)$|(^|/)\.githooks/" <<<"$CHANGED" | while IFS= read -r f; do [[ -f $f ]] && echo "$f"; done)
    exit $bad'
fi
if has '\.json$'; then
  run "JSON 能解析" bash -c 'for f in $(grep -E "\.json$" <<<"$CHANGED"); do [[ -f $f ]] || continue; python3 -m json.tool "$f" >/dev/null || { echo "坏 JSON：$f"; exit 1; }; done'
fi
if has '\.py$'; then
  run "Python 语法" bash -c 'for f in $(grep -E "\.py$" <<<"$CHANGED"); do [[ -f $f ]] || continue; python3 -m py_compile "$f" || exit 1; done'
fi

# ---- 本仓库专属检查（安装时按项目填写）----
# 技能仓库（只有说明文档 + 模板）：查文档能用、中英两版成对、模板能解析
run "SKILL.md 开头有 name 和 description" python3 - <<'PY'
import re, sys
for f in ("SKILL.md",):  # 中文版是给人看的，不要求开头
    head = open(f, encoding="utf-8").read().split("---")
    if len(head) < 3 or not re.search(r"^name: \S", head[1], re.M) or not re.search(r"^description: \S", head[1], re.M):
        sys.exit(f"{f}：开头要有 --- 包着的 name: 和 description:")
PY
run "每份英文文档都有中文版（X.md ↔ X.zh-CN.md）" bash -c '
  bad=0
  while IFS= read -r f; do
    case $f in *.zh-CN.md|CLAUDE.md|AGENTS.md) continue;; esac
    [[ -f ${f%.md}.zh-CN.md ]] || { echo "缺中文版：${f%.md}.zh-CN.md"; bad=1; }
  done < <(git ls-files "*.md")
  while IFS= read -r f; do [[ -f ${f%.zh-CN.md}.md ]] || { echo "中文版没有对应英文：${f}"; bad=1; }; done < <(git ls-files "*.zh-CN.md")
  exit $bad'
run "文档里的相对链接都指向存在的文件" python3 - <<'PY'
import re, subprocess, sys
from pathlib import Path
bad = []
for f in subprocess.run(["git", "ls-files", "*.md"], capture_output=True, text=True).stdout.split():
    text = re.sub(r"```.*?```", "", Path(f).read_text(encoding="utf-8"), flags=re.S)
    for target in re.findall(r"\]\(([^)\s]+)", text):
        if re.match(r"[a-z]+:|#", target):
            continue
        if not (Path(f).parent / target.split("#")[0]).exists():
            bad.append(f"{f} → {target}")
print("\n".join(bad)); sys.exit(1 if bad else 0)
PY
for f in $(git ls-files 'templates/*'); do
  case $f in
    *.py) run "模板能解析：${f}" python3 -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' "$f" ;;
    *.mjs|*.js) run "模板能解析：${f}" node --check "$f" ;;
    # node --check 对 .ts 不报语法错（实测），所以先剥类型再按 ES 模块解析
    *.ts) run "模板能解析：${f}" node --experimental-vm-modules --no-warnings --input-type=module -e '
      import { stripTypeScriptTypes } from "node:module"; import { readFileSync } from "node:fs"; import vm from "node:vm";
      try { new vm.SourceTextModule(stripTypeScriptTypes(readFileSync(process.argv[1], "utf8"))); }
      catch (e) { console.error(`${process.argv[1]}: ${e.message}`); process.exit(1); }' "$f" ;;
  esac
done
