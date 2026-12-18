---
title: "Loan application"
status: approved
created: 2026-12-18
---

# Loan application

## Overview

Customers apply online for a personal loan of up to 20 000 EUR. They answer questions over several steps, check their answers, and send the application.

## User Stories

- As a customer, I want to apply online in a few steps, so that I do not need to visit a branch.
- As a customer, I want to check and change my answers before I send them, so that the bank decides on correct data.

## Requirements

- REQ-001: The customer states their age. Customers under 18 cannot apply.
- REQ-002: The customer says how they work: employed or self-employed. An employed customer names their employer. A customer with a monthly income under 1 500 EUR adds a guarantor.
- REQ-003: The customer states their monthly income. With an income over 5 000 EUR, the customer uploads proof of income.
- REQ-004: The customer gives an email address for the decision and types it a second time to confirm it.
- REQ-005: The customer checks all answers on one page, including the employer, and can change any of them before sending.
- REQ-006: Sending can fail. The customer then sees an error and can send again without retyping anything.

## Acceptance Criteria

- AC-001: Given age 16, when the customer continues, then they see "You cannot apply".
- AC-002: Given an employed customer, when they continue, then they are asked for their employer.
- AC-003: Given an income over 5 000 EUR, when the customer continues, then they are asked to upload proof of income.
- AC-004: The review page shows age, employer, income and email, each with a Change link that returns to the review page.
- AC-005: When sending fails, the review page shows an error and keeps every answer.
- AC-006: When sending succeeds, the customer sees "Application sent" with a reference number.

## Out of Scope

- The bank's decision process and the approver's screens.
