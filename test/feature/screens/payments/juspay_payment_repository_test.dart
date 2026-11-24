import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swarna_bindu/feature/screens/payments/data/repository/juspay_payment_repository.dart';

void main() {
  test(
    'initiates with the payment payload and checks the returned order ID',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            final response = options.path.endsWith('/initiateJuspayPayment')
                ? {
                    'status': 'NEW',
                    'id': 'ordeh_123',
                    'order_id': 'ordmwswbwc70h93',
                    'payment_links': {
                      'web':
                          'https://smartgateway.hdfcuat.bank.in/payment-page/order/ordeh_123',
                    },
                  }
                : {
                    'order_id': 'ordmwswbwc70h93',
                    'status': 'CHARGED',
                    'amount': '1.00',
                  };
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: response,
              ),
            );
          },
        ),
      );

      final repository = JuspayPaymentRepository(dio);
      final initiation = await repository.initiatePayment(
        amount: '1.00',
        customerName: 'Customer',
        customerPhone: '9876543210',
      );
      final orderStatus = await repository.getOrderStatus(initiation.orderId);

      expect(requests, hasLength(2));
      expect(requests[0].method, 'POST');
      expect(
        requests[0].path,
        'https://paymentgateway.bindujewellery.com/initiateJuspayPayment',
      );
      expect(requests[0].data, {
        'amount': '1.00',
        'customerName': 'Customer',
        'customerPhone': '9876543210',
      });
      expect(
        requests[1].path,
        'https://paymentgateway.bindujewellery.com/orderStatus/ordmwswbwc70h93',
      );
      expect(orderStatus.isCharged, isTrue);

      dio.close();
    },
  );
}
