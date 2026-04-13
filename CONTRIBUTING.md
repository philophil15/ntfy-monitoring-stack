# Contributing

Thanks for your interest in contributing to ntfy-monitoring-stack!

## Adding a new alert script

1. Create `/alerts/your-check.sh`
2. Source the shared library: `source /opt/alerts/lib/notify.sh`
3. Use state files in `/var/lib/host-alerts/` for deduplication
4. Include cooldown logic for recurring checks
5. Use `notify critical|warning|info "Title" "Message" "tags"`

### Template

```bash
#!/usr/bin/env bash
set -uo pipefail
source /opt/alerts/lib/notify.sh 2>/dev/null || exit 0

STATE_DIR="/var/lib/host-alerts"
host=$(hostname)

# Your check logic here
if some_condition_is_bad; then
  notify warning "Something is wrong" \
    "Host: $host"$'\n'"Details here" \
    "warning,custom_tag" 2>/dev/null || true
fi
```

### Guidelines

- One script per concern (don't combine unrelated checks)
- Silent by default (only alert when something changes)
- Always `|| true` after `notify` calls (don't crash if ntfy is down)
- Use atomic state writes: `printf > file.new && mv file.new file`
- Add `flock` for scripts running more frequently than every 5 minutes
- Test with `bash -n your-script.sh` before submitting
- No hardcoded credentials — always read from `/etc/ntfy.env`

## Bug reports

Please include:
- OS and Docker version
- The exact error message
- Output of `bash -x /opt/alerts/broken-script.sh 2>&1 | tail -30`

## Code style

- Bash (no Python/Node dependencies for alert scripts)
- `set -uo pipefail` at minimum
- Quote all variables
- Use `$(command)` not backticks

## License

By contributing, you agree that your contributions will be licensed under MIT.
