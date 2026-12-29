---
title: "Loyalty Points"
status: draft
phase: 1
priority: P2
spec_version: 1
created: 2026-12-23
last_updated: 2026-12-23
---

## Overview
Customers collect points when they place an order. They can pay part of a later order with the points they have collected. The cafe owner sets how many points one euro earns, so each cafe controls the size of its reward.

## Goals
- Give customers a reason to order again.
- Let the cafe owner control the earning rate without help from a developer.
- Let customers see their balance and use it at checkout.

## Requirements
1. REQ-001: The cafe owner must be able to set the earn rate, as the number of points that one euro of order value earns.
2. REQ-002: The system must add points to the customer's balance when an order is placed, based on the earn rate in force at that moment.
3. REQ-003: The points for an order must be calculated from the amount the customer pays in money, not from the part paid with points.
4. REQ-004: The customer must be able to see their current points balance.
5. REQ-005: The customer must be able to pay part of an order with points during checkout. The rest is paid in money.
6. REQ-006: The customer must not be able to use more points than their current balance.
7. REQ-007: The customer must not be able to pay more than the order total with points.
8. REQ-008: The system must subtract the used points from the balance when the order is placed.
9. REQ-009: The system must return the used points and remove the earned points when an order is cancelled or refunded.
10. REQ-010: A change to the earn rate must apply only to orders placed after the change. Points already earned must not change.
11. REQ-011: The system must keep a history of every change to a customer's balance (earned, used, returned, removed), each linked to its order.
12. REQ-012: Points must be whole numbers. The system must round down any fractional points earned.

## User Stories
- As a customer, I want to collect points when I order so that I get a reward for coming back.
- As a customer, I want to pay part of an order with my points so that I spend less money.
- As a customer, I want to see my balance so that I know how much I can use.
- As a cafe owner, I want to set how many points one euro gives so that I control the cost of the program.

## Acceptance Criteria
- [ ] AC-1: Given the owner has set the rate to 10 points per euro, when a customer pays 4.50 euro in money for an order, then 45 points are added to their balance.
- [ ] AC-2: Given the rate is 10 points per euro, when a customer pays 4.55 euro in money, then 45 points are added (fractions are rounded down).
- [ ] AC-3: Given an order paid partly with points, when the order is placed, then points are earned only on the money part.
- [ ] AC-4: Given a customer has 120 points, when they open their account or checkout, then they see a balance of 120 points.
- [ ] AC-5: Given a customer has 120 points and 100 points are worth 1 euro (the default in Open Questions), when they choose to pay with 100 points at checkout, then the amount due in money is reduced by 1 euro and the balance becomes 20 after the order is placed.
- [ ] AC-6: Given a customer has 120 points, when they try to use 121 points, then the system refuses and the balance does not change.
- [ ] AC-7: Given an order total that is lower than the value of the points the customer entered, when they try to use them, then the system refuses to use more points than the order total needs.
- [ ] AC-8: Given a customer has 0 points, when they reach checkout, then no points can be used and the order is paid fully in money.
- [ ] AC-9: Given a customer used 100 points on an order, when the order is cancelled, then the 100 points are returned and any points earned on that order are removed.
- [ ] AC-10: Given a customer earned points on an order, when the order is refunded, then the points earned on it are removed from the balance.
- [ ] AC-11: Given the owner changes the rate from 10 to 5 points per euro, when a customer who earned points earlier looks at their balance, then the earlier points are unchanged, and the next order earns at 5 points per euro.
- [ ] AC-12: Given any order that earned or used points, when the balance history is viewed, then it shows one entry per change with the order it belongs to.
- [ ] AC-13: Given the owner enters a rate that is negative, not a number, or not a whole number, when they save it, then the system rejects it and keeps the current rate.
- [ ] AC-14: Given the rate is 0, when a customer places an order, then no points are earned.

## Out of Scope
- Points that expire: the first version keeps points until used. See Open Questions.
- Reward tiers, bonus points, birthday offers or promotions: they can be a later feature.
- Transfer of points between customers.
- Cash value or withdrawal of points.
- Different rates per product or per customer.
- Guest checkout without an account: points need a customer identity.

## Open Questions
- How many euros is one point worth when the customer pays with points? Default: 100 points are worth 1 euro, fixed, with no owner setting. Resolved by: the owner, before tech-spec.
- Is there a limit on how much of one order can be paid with points? Default: no limit except the order total (REQ-007). Resolved by: the owner, before tech-spec.
- Do points expire? Default: they never expire. Resolved by: the owner, before tech-spec. If they do expire, the time rules (end of day or exact moment, and time zone) must be defined.
- Who changes the earn rate, and does it need a separate role? Default: any user who already manages cafe settings. Resolved by: tech-spec.
- Is the earn rate applied to the order value with or without tax and tip? Default: the amount paid in money, including tax and excluding tip. Resolved by: the owner, before tech-spec.
- Are points earned when the order is placed or when it is completed (picked up or paid)? Default: when the order is placed, and removed if it is cancelled (REQ-002, REQ-009). Resolved by: the owner, before tech-spec.
