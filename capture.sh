#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CAPTURE_URL="${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
CAPTURE_DIR="${CAPTURE_DIR:?Set CAPTURE_DIR to an output directory}"

run() {
  /usr/bin/time -p "$@"
}

[[ "$CAPTURE_URL" =~ ^https?:// ]] || { echo 'CAPTURE_URL must be an HTTP(S) URL.' >&2; exit 1; }
run mkdir -p "$CAPTURE_DIR"
CAPTURE_DIR="$(cd "$CAPTURE_DIR" && pwd)"
case "$CAPTURE_DIR/" in
  "$PROJECT_DIR/"*) echo 'CAPTURE_DIR must be outside the project source tree.' >&2; exit 1 ;;
esac

run node --input-type=module <<'NODE'
import { createRequire } from 'node:module'
import { readFileSync, mkdirSync } from 'node:fs'
import { join, resolve } from 'node:path'

const url = process.env.CAPTURE_URL
const output = resolve(process.env.CAPTURE_DIR)
const runtime = join(process.env.HOME, '.local/share/omgithub-playwright')
const require = createRequire(join(runtime, 'package.json'))
const { chromium } = require('playwright')
const configPath = join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json')
const config = JSON.parse(readFileSync(configPath, 'utf8'))
if (process.platform === 'linux') {
  try { process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim() } catch {}
}
mkdirSync(output, { recursive: true })
const temporary = error => Object.assign(error, { exitCode: 75 })
let browser
let exitCode = 0
try {
  browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }).catch(temporary)
  for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 }).catch(temporary)
    page.setDefaultTimeout(30000)
    const pageErrors = []
    page.on('pageerror', error => pageErrors.push(error.message))
    let response
    try {
      response = await page.goto(url, { waitUntil: 'load', timeout: 45000 })
    } catch (error) {
      await page.close().catch(() => {})
      throw temporary(error)
    }
    if (!response?.ok()) {
      await page.close().catch(() => {})
      const status = response?.status()
      const retryable = !status || [408, 429, 500, 502, 503, 504].includes(status)
      throw Object.assign(new Error(`Preview navigation returned HTTP ${status ?? 'no response'}: ${url}`), { exitCode: retryable ? 75 : 1 })
    }
    try {
      await page.locator('canvas').waitFor({ state: 'visible', timeout: 15000 })
      await page.waitForFunction(() => {
        const canvas = document.querySelector('canvas')
        const heading = document.querySelector('.brand')
        return document.readyState === 'complete' && canvas && canvas.width > 0 && canvas.height > 0 && heading?.textContent?.includes('JUGGER')
      }, { timeout: 15000 })
      await page.evaluate(() => document.fonts.ready)
      await page.waitForTimeout(500)
      if (pageErrors.length) throw new Error(`Page runtime error: ${pageErrors.join('; ')}`)
      await page.screenshot({ path: join(output, `final-${name}.png`), fullPage: false, timeout: 30000 })
      console.log(`Captured ${name} ${width}x${height} from ${url}`)
    } catch (error) {
      if (error.name === 'TimeoutError' || !browser.isConnected()) throw temporary(error)
      throw error
    } finally {
      await page.close().catch(() => {})
    }
  }
} catch (error) {
  console.error(error)
  exitCode = error.exitCode || 1
} finally {
  if (browser) {
    try { await browser.close() }
    catch (error) { console.error(error); exitCode ||= 75 }
  }
}
process.exitCode = exitCode
NODE
