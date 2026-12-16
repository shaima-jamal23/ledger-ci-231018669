#!/usr/bin/env bash
set -uo pipefail

failures=0

check_structure() {
  local path
  echo "=== Phase 1: Structure ==="
  for path in batches scripts tests/sample_batches; do
    if [[ -d "$path" ]]; then
      echo "[PASS] Directory exists: $path"
    else
      echo "[FAIL] Missing directory: $path"
      failures=$((failures + 1))
    fi
  done
  if [[ -f tests/expected_output.txt ]]; then
    echo "[PASS] Expected output exists"
  else
    echo "[FAIL] Missing tests/expected_output.txt"
    failures=$((failures + 1))
  fi
}

check_scripts() {
  local script first_line
  echo "=== Phase 2: Script Hygiene & Syntax ==="
  shopt -s nullglob
  local scripts_found=(scripts/*.sh)
  if (( ${#scripts_found[@]} == 0 )); then
    echo "[FAIL] No shell scripts found in scripts/"
    failures=$((failures + 1))
    return
  fi
  for script in "${scripts_found[@]}"; do
    IFS= read -r first_line < "$script" || true
    if [[ "$first_line" == '#!/usr/bin/env bash' || "$first_line" == '#!/bin/bash' ]]; then
      echo "[PASS] Bash shebang: $script"
    else
      echo "[FAIL] Invalid Bash shebang: $script"
      failures=$((failures + 1))
    fi
    if [[ -x "$script" ]]; then
      echo "[PASS] Executable: $script"
    else
      echo "[FAIL] Not executable: $script"
      failures=$((failures + 1))
    fi
    if bash -n "$script"; then
      echo "[PASS] Syntax valid: $script"
    else
      echo "[FAIL] Syntax error: $script"
      failures=$((failures + 1))
    fi
  done
}

check_secrets() {
  echo "=== Phase 3: Secret Scan ==="
  local matches
  if matches=$(grep -rnE --exclude="check_ledger.sh" \
      'CARD_NUMBER=|CVV=|SECRET_KEY=' batches/ scripts/ 2>/dev/null); then
    echo "[FAIL] Possible hard-coded secret detected:"
    echo "$matches"
    failures=$((failures + 1))
  else
    echo "[PASS] No prohibited credential patterns found"
  fi
}

check_batches() {
  echo "=== Phase 4: CSV Schema Validation ==="
  shopt -s nullglob
  local csv_files=(batches/*.csv)
  local filepath line_number tx_id category status amount extra
  if (( ${#csv_files[@]} == 0 )); then
    echo "[FAIL] No production CSV files found"
    failures=$((failures + 1))
    return
  fi

  for filepath in "${csv_files[@]}"; do
    if [[ ! -s "$filepath" ]]; then
      echo "[FAIL] Empty CSV file: $filepath"
      failures=$((failures + 1))
      continue
    fi
    line_number=0
    while IFS=, read -r tx_id category status amount extra; do
      line_number=$((line_number + 1))
      if [[ -z "$tx_id" || -z "$category" || -n "$extra" ]]; then
        echo "[FAIL] $filepath:$line_number must have exactly 4 columns"
        failures=$((failures + 1))
        continue
      fi
      if [[ ! "$status" =~ ^(APPROVED|DECLINED|FLAGGED)$ ]]; then
        echo "[FAIL] $filepath:$line_number invalid status: $status"
        failures=$((failures + 1))
      fi
      if [[ ! "$amount" =~ ^[0-9]+$ ]] || (( 10#$amount <= 0 )); then
        echo "[FAIL] $filepath:$line_number amount must be a positive integer"
        failures=$((failures + 1))
      fi
    done < "$filepath"
  done
}

check_functional_test() {
  echo "=== Phase 5: Automated Functional Test ==="
  if diff -u <(./scripts/generate_ledger.sh tests/sample_batches) tests/expected_output.txt; then
    echo "[PASS] Generated report matches expected output"
  else
    echo "[FAIL] Functional diff test failed"
    failures=$((failures + 1))
  fi
}

check_structure
check_scripts
check_secrets
check_batches
check_functional_test

if (( failures == 0 )); then
  echo "RESULT: ALL CHECKS PASSED!"
  exit 0
else
  echo "RESULT: $failures CHECK(S) FAILED!" >&2
  exit 1
fi
