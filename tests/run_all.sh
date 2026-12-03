#!/usr/bin/env bash
# All checks outside SketchUp: syntax + build, pure logic (minitest), SketchUp side
# (minitest against the API stand-in), panel (headless Chromium).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
export LANG=C.UTF-8 LC_ALL=C.UTF-8
fail=0
python3 tools/build.py --check || fail=1
ruby tests/logic_test.rb || fail=1
ruby tests/main_test.rb || fail=1
node --test tests/bake_test.js || fail=1
if python3 -c "import playwright" 2>/dev/null; then python3 tests/ui_test.py || fail=1; python3 tests/bake_page_test.py || fail=1
else echo "(playwright not installed: skipping the panel test)"; fi
[ $fail = 0 ] && echo "ALL PASSED" || echo "SOMETHING FAILED"
exit $fail
