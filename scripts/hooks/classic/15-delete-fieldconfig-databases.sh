#!/usr/bin/env bash
set -euo pipefail

hook_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${hook_dir}/../15-delete-fieldconfig-databases.sh" classic
