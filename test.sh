#!/usr/bin/env bash
#
# test.sh — Local test suite for ntfy-monitoring-stack
# Run: ./test.sh
#
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass=0
fail=0

check() {
  if eval "$2" > /dev/null 2>&1; then
    echo -e "  ${GREEN}✓${NC} $1"
    pass=$((pass+1))
  else
    echo -e "  ${RED}✗${NC} $1"
    fail=$((fail+1))
  fi
}

echo "ntfy-monitoring-stack — Test Suite"
echo

echo "Syntax:"
for f in alerts/*.sh alerts/lib/*.sh setup.sh uninstall.sh; do
  check "bash -n $f" "bash -n $f"
done

echo
echo "Permissions:"
for f in alerts/*.sh alerts/lib/*.sh setup.sh uninstall.sh; do
  check "$f is executable" "[[ -x $f ]]"
done

echo
echo "No hardcoded credentials:"
check "No passwords in scripts" "! grep -rEn 'password\s*=\s*[A-Za-z0-9]{16,}' alerts/ setup.sh --include='*.sh' 2>/dev/null | grep -v CHANGE_ME | grep -v MYSQL_ROOT | grep -v NTFY_PASS | grep -q ."

echo
echo "No hardcoded domains:"
check "No testzimmer references" "! grep -rn 'testzimmer' alerts/ config/ setup.sh uninstall.sh 2>/dev/null | grep -v 'Testzimmer GbR' | grep -q ."

echo
echo "Required files:"
check "setup.sh exists" "[[ -f setup.sh ]]"
check "uninstall.sh exists" "[[ -f uninstall.sh ]]"
check "notify.sh library exists" "[[ -f alerts/lib/notify.sh ]]"
check "README.md exists" "[[ -f README.md ]]"
check "LICENSE exists" "[[ -f LICENSE ]]"
check "CONTRIBUTING.md exists" "[[ -f CONTRIBUTING.md ]]"
check "docker-compose.yml exists" "[[ -f config/docker-compose.yml ]]"
check "server.yml exists" "[[ -f config/server.yml ]]"
check "nginx.conf exists" "[[ -f config/nginx.conf ]]"
check "ntfy.env.example exists" "[[ -f config/ntfy.env.example ]]"
check "cron template exists" "[[ -f cron/host-alerts ]]"

echo
echo "Script count:"
total=$(ls alerts/*.sh 2>/dev/null | wc -l | tr -d ' ')
check "≥20 alert scripts ($total found)" "[[ $total -ge 20 ]]"

echo
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo -e "  ${GREEN}$pass passed${NC}, ${RED}$fail failed${NC}"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━"
[[ $fail -eq 0 ]] && exit 0 || exit 1
