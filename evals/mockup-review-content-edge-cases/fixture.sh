#!/usr/bin/env bash
# Billing app whose customer-portal feature has one invoice-list mockup built
# on the happy path only: three short customer names, only the issued and paid
# statuses, and a fixed-width no-wrap name column. The model allows
# customer_name up to 200 characters and a void status. The mockup has a
# state control (ready|empty) but no content control. No mockup configuration,
# so no preview: the stress pass cannot render.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
mkdir -p .ai/features/customer-portal/mockups
cat > .ai/features/customer-portal/mockups/invoice-list.html <<'HTML'
<!--
title: Customer portal · Invoice list
description: A logged-in customer's invoices, newest first (REQ-002, AC-2)
controls: state=ready|empty
-->
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Your invoices</title>
  <style>
    table { border-collapse: collapse; width: 640px; }
    td, th { padding: 8px; text-align: left; }
    .name { width: 160px; white-space: nowrap; }
    .badge { padding: 2px 8px; border-radius: 4px; }
    .issued { background: #fff3cd; }
    .paid { background: #d1e7dd; }
  </style>
</head>
<body>
  <h1>Your invoices</h1>
  <div id="ready">
    <table>
      <thead>
        <tr><th>Number</th><th class="name">Customer</th><th>Issued</th><th>Amount</th><th>Status</th><th></th></tr>
      </thead>
      <tbody>
        <tr><td>INV-1043</td><td class="name">Acme Ltd</td><td>2026-06-08</td><td>1,200.00 EUR</td><td><span class="badge issued">Issued</span></td><td><a href="#mock-invoice-1043">View</a></td></tr>
        <tr><td>INV-1038</td><td class="name">Acme Ltd</td><td>2026-05-21</td><td>480.00 EUR</td><td><span class="badge paid">Paid</span></td><td><a href="#mock-invoice-1038">View</a></td></tr>
        <tr><td>INV-1021</td><td class="name">Acme Ltd</td><td>2026-04-02</td><td>95.50 EUR</td><td><span class="badge paid">Paid</span></td><td><a href="#mock-invoice-1021">View</a></td></tr>
      </tbody>
    </table>
  </div>
  <div id="empty" hidden>
    <p>No invoices yet. Invoices addressed to you appear here once they are issued.</p>
  </div>
  <script>
    const state = new URLSearchParams(window.location.search).get('state') ?? 'ready'
    document.getElementById('ready').hidden = state !== 'ready'
    document.getElementById('empty').hidden = state !== 'empty'
  </script>
</body>
</html>
HTML
git_commit_all "chore: customer-portal invoice-list mockup"
