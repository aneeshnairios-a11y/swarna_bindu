import 'package:flutter_test/flutter_test.dart';
import 'package:swarna_bindu/feature/screens/payments/data/models/juspay_payment_initiation_model.dart';

void main() {
  test('parses the generated order ID and web payment link', () {
    final initiation = JuspayPaymentInitiationModel.fromJson({
      'status': 'NEW',
      'id': 'ordeh_123',
      'order_id': 'ordmwswbwc70h93',
      'payment_links': {
        'web':
            'https://smartgateway.hdfcuat.bank.in/payment-page/order/ordeh_123',
      },
    });

    expect(initiation.orderId, 'ordmwswbwc70h93');
    expect(
      initiation.paymentUrl,
      'https://smartgateway.hdfcuat.bank.in/payment-page/order/ordeh_123',
    );
  });

  test('rejects a missing order ID or non-HTTPS payment link', () {
    expect(
      () => JuspayPaymentInitiationModel.fromJson({
        'status': 'NEW',
        'id': 'ordeh_123',
        'payment_links': {'web': 'https://example.com/payment'},
      }),
      throwsFormatException,
    );

    expect(
      () => JuspayPaymentInitiationModel.fromJson({
        'status': 'NEW',
        'id': 'ordeh_123',
        'order_id': 'ordmwswbwc70h93',
        'payment_links': {'web': 'http://example.com/payment'},
      }),
      throwsFormatException,
    );
  });
}
