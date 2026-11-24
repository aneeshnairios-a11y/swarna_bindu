
class JuspayOrderStatusModel {
  const JuspayOrderStatusModel({
    required this.orderId,
    required this.status,
    required this.amount,
  });

  final String orderId;
  final String status;
  final num amount;

  bool get isCharged => status.toUpperCase() == 'CHARGED';

  factory JuspayOrderStatusModel.fromJson(Map<String, dynamic> json) {
    return JuspayOrderStatusModel(
      orderId: json['order_id']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      amount: switch (json['amount']) {
        num amount => amount,
        String amount => num.tryParse(amount) ?? 0,
        _ => 0,
      },
    );
  }
}
