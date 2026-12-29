#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
PORT="${PORT:-3000}"
BUILD_DIR="$PROJECT_DIR/dist"
DEPLOYMENT_FILE="/home/runner/work/_temp/omgithub-web/deployment-output.json"

run() {
  /usr/bin/time -p "$@"
}

[[ "$PORT" =~ ^[0-9]+$ ]] || { echo "PORT must be numeric: $PORT" >&2; exit 1; }
run test -f "$PROJECT_DIR/app/index.html"

if [[ -f "$PROJECT_DIR/package.json" ]]; then
  run npm install
  if run node -e 'process.exit(require(process.argv[1]).scripts?.build ? 0 : 1)' "$PROJECT_DIR/package.json"; then
    run npm run build
  else
    run mkdir -p "$BUILD_DIR"
    run cp -R "$PROJECT_DIR/app/." "$BUILD_DIR/"
  fi
else
  run mkdir -p "$BUILD_DIR"
  run cp -R "$PROJECT_DIR/app/." "$BUILD_DIR/"
fi
run test -f "$BUILD_DIR/index.html"
run mkdir -p "$(dirname "$DEPLOYMENT_FILE")"
run node -e 'const fs=require("node:fs"); const path=require("node:path"); const project=path.resolve(process.argv[1]); const directory=path.resolve(process.argv[2]); fs.writeFileSync(process.argv[3], JSON.stringify({project,directory}, null, 2)+"\n")' "$PROJECT_DIR" "$BUILD_DIR" "$DEPLOYMENT_FILE"

# Keep the server in the foreground so the controller can monitor its lifecycle.
run python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$BUILD_DIR"
