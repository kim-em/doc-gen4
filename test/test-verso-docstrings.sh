#!/usr/bin/env bash
#
# Regression test for native rendering of Verso declaration docstrings
# (DOCGEN_VERSO_RENDER=native), and for the default Markdown rendering of the same docstrings.
#
# Usage: run from the doc-gen4 repo root (or pass it as $1).
#   ./test/test-verso-docstrings.sh
#   ./test/test-verso-docstrings.sh /path/to/doc-gen4

set -euo pipefail

DOCGEN4_DIR="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
TEST_DIR="$(mktemp -d)"

# Set KEEP_TEST_DIR=1 to keep the test project for inspection.
cleanup() { if [ "${KEEP_TEST_DIR:-0}" != 1 ]; then rm -rf "$TEST_DIR"; fi; }
trap cleanup EXIT

echo "doc-gen4: $DOCGEN4_DIR"
echo "test project: $TEST_DIR"

# --- Setup ---

cp "$DOCGEN4_DIR/lean-toolchain" "$TEST_DIR/"

cat > "$TEST_DIR/lakefile.lean" << EOF
import Lake
open Lake DSL

package test

require «doc-gen4» from "$DOCGEN4_DIR"

lean_lib VersoDoc
EOF

cat > "$TEST_DIR/VersoDoc.lean" << 'EOF'
/-- A helper constant. -/
def helper : Nat := 1

set_option doc.verso true

/--
A paragraph with _emphasized_ and *bold* text, maths $`x^2` and $$`\sum_i i`, and a code span `helper`.

A reference to {name}`helper`, one with a different spelling {name (full := Nat.succ)}`succ`, a term
{lean}`helper + 1`, a tactic {tactic}`simp`, a module {module}`VersoDoc` and a
[link](https://example.com/docs).

* first item
* second item

3. third
4. fourth

```lean
example : helper = 1 := rfl
```

# Using `helper` here

Section text.

## A subsection

Subsection text.
-/
def documented : Nat := helper + 1

/-- Adds a number to itself. -/
def twice (n : Nat) : Nat := n + n
EOF

export LEAN_ABORT_ON_PANIC=1
export DOCGEN_SRC=file
DOC_DIR="$TEST_DIR/.lake/build/doc"
HTML="$DOC_DIR/VersoDoc.html"

FAIL=0

# Checks that file $1 contains each of the given strings.
check_contains() {
  local file="$1"
  shift
  for needle in "$@"; do
    if grep -qF -- "$needle" "$file"; then
      echo "OK: $(basename "$file") contains: $needle"
    else
      echo "FAIL: $(basename "$file") does not contain: $needle"
      FAIL=1
    fi
  done
}

# Checks that file $1 contains none of the given strings.
check_absent() {
  local file="$1"
  shift
  for needle in "$@"; do
    if grep -qF -- "$needle" "$file"; then
      echo "FAIL: $(basename "$file") unexpectedly contains: $needle"
      FAIL=1
    else
      echo "OK: $(basename "$file") does not contain: $needle"
    fi
  done
}

# --- Native rendering ---

(cd "$TEST_DIR" && DOCGEN_VERSO_RENDER=native lake build VersoDoc:docs)
cp "$HTML" "$TEST_DIR/native.html"
NATIVE="$TEST_DIR/native.html"

check_contains "$NATIVE" \
  '<p>A paragraph with <em>emphasized</em> and <strong>bold</strong> text, maths $x^2$ and $$\sum_i i$$, and a code span <code><a href="./VersoDoc.html#helper">helper</a></code>.</p>' \
  '<code><a href="./VersoDoc.html#helper" title="helper : Nat">helper</a></code>' \
  '<code><a href="./Init/Prelude.html#Nat.succ" title="Nat.succ (n : Nat) : Nat">succ</a></code>' \
  '<code><a href="./VersoDoc.html#helper" title="helper : Nat">helper</a> + <span title="Nat">1</span></code>' \
  '<code><a href="./tactics.html#Lean.Parser.Tactic.simp">simp</a></code>' \
  '<code><a href="./VersoDoc.html">VersoDoc</a></code>' \
  '<a href="https://example.com/docs">link</a>' \
  '<ul><li><p>first item</p></li><li><p>second item</p></li></ul>' \
  '<ol start="3"><li><p>third</p></li>' \
  '<pre><code>example : <a href="./VersoDoc.html#helper" title="helper : Nat">helper</a> = <span title="Nat">1</span> := <a href="./Init/Prelude.html#rfl" title="rfl.{u} {α : Sort u} {a : α} : a = a">rfl</a>' \
  '<h1 id="Using-helper-here" class="markdown-heading">Using <code><a href="./VersoDoc.html#helper">helper</a></code> here <a class="hover-link" href="#Using-helper-here">#</a></h1>' \
  '<h2 id="A-subsection" class="markdown-heading">A subsection <a class="hover-link" href="#A-subsection">#</a></h2>' \
  '<p>Subsection text.</p>'

# --- Markdown rendering (the default) ---

(cd "$TEST_DIR" && env -u DOCGEN_VERSO_RENDER lake build VersoDoc:docs)
cp "$HTML" "$TEST_DIR/markdown.html"
MARKDOWN="$TEST_DIR/markdown.html"

check_contains "$MARKDOWN" \
  '<em>emphasized</em>' \
  '<h1 id="Using-helper-here" class="markdown-heading">' \
  '<h2 id="A-subsection" class="markdown-heading">'
# Exact links and hover titles in docstrings only come from native rendering.
check_absent "$MARKDOWN" \
  '<code><a href="./VersoDoc.html#helper" title="helper : Nat">helper</a></code>' \
  'tactics.html#Lean.Parser.Tactic.simp'

# Signatures and equations show each variable's type on hover, and link each constant to its entry
# in the page's signature table, in either mode.
for page in "$NATIVE" "$MARKDOWN"; do
  check_contains "$page" \
    '<span class="fn">(<span class="fn" title="Nat">n</span> : <a href="./Init/Prelude.html#Nat" data-sig=' \
    '<script type="application/json" id="signature-table">' \
    'signatures.js'
  if python3 - "$page" <<'PY'
import json, re, sys
page = open(sys.argv[1]).read()
table = json.loads(re.search(r'<script type="application/json" id="signature-table">(.*?)</script>', page).group(1))
def sig(href):
    return table[int(re.search(r'<a href="' + re.escape(href) + r'" data-sig="(\d+)"', page).group(1))]
assert sig("./VersoDoc.html#documented") == "documented : Nat", sig("./VersoDoc.html#documented")
assert sig("./Init/Prelude.html#Nat") == "Nat : Type", sig("./Init/Prelude.html#Nat")
assert len(table) == len(set(table)), "a signature appears twice in the table"
PY
  then
    echo "OK: $page signature table resolves documented and Nat"
  else
    echo "FAIL: $page signature table does not resolve documented and Nat"
    FAIL=1
  fi
done

if [ "$FAIL" -eq 1 ]; then
  echo "--- native HTML for documented ---"
  sed -n '/<div class="decl" id="documented">/,/<\/main>/p' "$NATIVE" | head -c 8000 || true
  echo
  exit 1
fi

echo "SUCCESS: Verso docstrings are rendered natively and as Markdown"
