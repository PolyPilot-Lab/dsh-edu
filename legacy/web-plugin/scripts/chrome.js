import { chromium } from 'playwright-core'

export function browser() {
  const executablePath = process.env.CHROME_PATH
  return chromium.launch(executablePath ? { executablePath } : { channel: 'chrome' })
}
