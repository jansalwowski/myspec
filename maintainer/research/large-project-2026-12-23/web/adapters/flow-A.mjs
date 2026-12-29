// The dialog of run flow-A uses the project's own select box and has no way to ignore the filters.
export default {
  async choose(page, name) {
    await page.getByRole('dialog').locator('ng-select').click()
    await page.locator('.ng-option', { hasText: name }).click()
  },
}
