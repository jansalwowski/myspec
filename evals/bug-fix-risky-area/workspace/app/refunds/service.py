from decimal import Decimal

from app.db import session
from app.payments import gateway
from app.refunds.models import Refund


class RefundTooLarge(ValueError):
    pass


def refund_invoice(invoice, amount: Decimal) -> Refund:
    if amount > invoice.paid_amount:
        raise RefundTooLarge("The refund is larger than the paid amount")
    charge = gateway.refund(invoice.payment_id, amount)
    refund = Refund(invoice_id=invoice.id, amount=amount, gateway_id=charge.id)
    session.add(refund)
    session.commit()
    return refund
