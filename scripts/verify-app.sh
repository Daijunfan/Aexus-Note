#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"
npm run typecheck
npm run build
cargo clippy --locked --workspace --all-targets -- -D warnings
cargo test --locked --workspace
printf '%s\n' 'Compilation and Rust tests passed. Visual, native and end-to-end acceptance require the isolated scripts/cross harnesses.'
