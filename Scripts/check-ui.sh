#!/bin/bash
set -euo pipefail
exec "$(dirname "$0")/check-all.sh" --ui-only
