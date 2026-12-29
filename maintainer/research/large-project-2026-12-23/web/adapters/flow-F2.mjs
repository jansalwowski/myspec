// The dialog of run flow-F2 has another button text and no way to ignore the filters. The session
// asked about that, and the simulated user chose "API only".
const button = (page) => page.getByRole('dialog').getByRole('button', { name: 'Run workflow', exact: true })
export default {
  confirmation: (page) => button(page).isVisible(),
  run: (page) => button(page).click(),
}
