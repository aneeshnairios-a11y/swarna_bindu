import 'package:flutter_test/flutter_test.dart';
import 'package:swarna_bindu/feature/screens/payments/data/models/payment_initialize_model.dart';
import 'package:swarna_bindu/feature/screens/payments/data/models/payment_history_model.dart';
import 'package:swarna_bindu/feature/screens/payments/data/models/payment_receipt_model.dart';
import 'package:swarna_bindu/feature/screens/payments/data/models/payment_verify_model.dart';

void main() {
  group('PaymentInitializeModel', () {
    test('parses the backend SDK session', () {
      final result = PaymentInitializeModel.fromJson({
        'transactionId': 'txn-123',
        'orderId': 'ord-123',
        'hdfcOrderId': 'ord-123',
        'amount': 5000,
        'gst': 0,
        'convenienceFee': 0,
        'totalPayable': 5000,
        'schemeName': 'Swarna Bindu Popular',
        'sdkPayload': {'order_id': 'ord-123'},
      });

      expect(result.transactionId, 'txn-123');
      expect(result.totalPayable, 5000);
      expect(result.sdkPayload['order_id'], 'ord-123');
    });

    test('rejects sessions without payable amount or SDK payload', () {
      expect(
        () => PaymentInitializeModel.fromJson({
          'transactionId': 'txn-123',
          'orderId': 'ord-123',
          'totalPayable': 5000,
        }),
        throwsFormatException,
      );
    });
  });

  group('PaymentReceiptModel', () {
    test('prefers HDFC order ID and falls back to order ID', () {
      final hdfcResult = PaymentReceiptModel.fromJson({
        'receipt': {
          'orderId': 'ORD-123',
          'hdfcOrderId': 'HDFC-123',
        },
      });
      final fallbackResult = PaymentReceiptModel.fromJson({
        'receipt': {'orderId': 'ORD-456'},
      });

      expect(hdfcResult.effectiveOrderId, 'HDFC-123');
      expect(fallbackResult.effectiveOrderId, 'ORD-456');
    });

    test('parses the HDFC order ID from payment history', () {
      final result = PaymentHistoryItemModel.fromJson({
        'transactionId': 'txn-123',
        'orderId': 'ORD-123',
        'hdfcOrderId': 'HDFC-123',
      });

      expect(result.effectiveOrderId, 'HDFC-123');
    });
  });

  group('PaymentVerifyModel', () {
    test('parses a server-verified charged payment', () {
      final result = PaymentVerifyModel.fromJson({
        'success': true,
        'payment': {
          'transactionId': 'txn-123',
          'invoiceNo': 'INV-123',
          'orderId': 'ord-123',
          'hdfcOrderId': 'hdfc-123',
          'amountPaid': 5000,
          'goldGained': 0.714,
          'status': 'CHARGED',
          'gatewayStatus': 'CHARGED',
        },
        'userScheme': {
          'id': 'scheme-123',
          'goldAccumulated': 0.714,
          'totalPaid': 5000,
        },
        'alreadyProcessed': true,
      });

      expect(result.isSuccessful, isTrue);
      expect(result.payment?.transactionId, 'txn-123');
      expect(result.payment?.effectiveOrderId, 'hdfc-123');
      expect(result.userScheme?.goldAccumulated, 0.714);
      expect(result.alreadyProcessed, isTrue);
    });

    test('parses pending and failed verification responses', () {
      final pending = PaymentVerifyModel.fromJson({
        'success': false,
        'errorCode': 'PAYMENT_PENDING',
        'data': {
          'transactionId': 'txn-123',
          'orderId': 'ord-123',
          'gatewayStatus': 'PENDING_VBV',
        },
      });
      final failed = PaymentVerifyModel.fromJson({
        'transactionId': 'txn-123',
        'orderId': 'ord-123',
        'errorCode': 'PAYMENT_FAILED',
        'gatewayStatus': 'AUTHENTICATION_FAILED',
      });

      expect(pending.isPending, isTrue);
      expect(failed.isFailed, isTrue);
    });

    test('rejects incomplete successful responses', () {
      expect(
        () => PaymentVerifyModel.fromJson({
          'payment': {
            'transactionId': 'txn-123',
            'status': 'SUCCESSFUL',
            'amountPaid': 5000,
          },
        }),
        throwsFormatException,
      );
    });
  });
}
