#!/usr/bin/env python3
"""从 settings.methods.dart 的 persist() 生成统一后端 kv 条目映射函数。

读取 persist() 里全部 prefs.setX('key', expr) 调用，机械转换为
  '<key>': jsonEncode(expr),
映射表，写入 stdout。单源原则：save 清单以 persist() 为准，kv 镜像
由本脚本生成，杜绝两份清单漂移。
"""
import re
import sys

SRC = r"D:\XianYu-Music\XianYu-Music-Mobile\lib\src\core\settings.methods.dart"

src = open(SRC, encoding="utf-8").read()
m = re.search(r"Future<void> persist\(AppSettings next\) async \{.*?\n  \}\n", src, re.S)
body = m.group(0)

out = []
i = 0
pat = re.compile(r"prefs\.(set\w+)\(")
count = 0
for mm in pat.finditer(body):
    # 从 set( 的开括号做括号配对，取完整调用文本
    start = mm.end()  # 指向 '(' 后
    depth = 1
    j = start
    while depth > 0 and j < len(body):
        c = body[j]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        j += 1
    call = body[start : j - 1]
    km = re.match(r"\s*'(\w+)'\s*,\s*(.*)$", call, re.S)
    if not km:
        print(f"!! 无法解析调用: {call[:80]!r}", file=sys.stderr)
        continue
    key, expr = km.group(1), km.group(2).strip()
    expr = " ".join(expr.split())
    out.append(f"      '{key}': jsonEncode({expr}),")
    count += 1

print(f"// 由 tool/gen_settings_kv.py 从 persist() 机械生成（{count} 键），勿手改；")
print("// persist() 清单变更后重跑脚本。键名与加载侧 prefs.getX 一一对应。")
print("String _settingsKvEntriesJson(AppSettings s) =>")
print("    jsonEncode({")
print("\n".join(out))
print("    });")
print(f"// total: {count}", file=sys.stderr)
