import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swarna_bindu/feature/screens/payments/data/models/payment_dues_model.dart';
import 'package:swarna_bindu/feature/screens/payments/presentation/viewmodels/payment_viewmodel.dart';

void main() {
  const scheme = DueSchemeModel(
    userSchemeId: 'scheme-1',
    schemeName: 'Test Scheme',
    monthlyInvestment: 10,
    paidInstallments: 0,
    totalInstallments: 12,
    pendingDuesCount: 2,
    pendingAmount: 20,
    nextDueAmount: 10,
    nextDueDate: null,
    status: 'ACTIVE',
    isMatured: false,
  );
  const dues = PaymentDuesModel(
    totalPendingAmount: 20,
    nextDueAmount: 10,
    nextDueDate: null,
    schemes: [scheme],
  );

  test('test amount overrides the normal scheme amount', () {
    const state = PaymentState(userSchemeId: 'scheme-1', dues: dues);

    expect(state.selectedAmount, 10);
    expect(
      state.copyWith(testAmountOverride: 5).selectedAmount,
      5,
    );
  });

  test('clearing test amount restores the selected installment amount', () {
    const state = PaymentState(userSchemeId: 'scheme-1', dues: dues);

    final resetState = state
        .copyWith(testAmountOverride: 1)
        .copyWith(clearTestAmountOverride: true);

    expect(resetState.selectedAmount, 10);
  });

  test(
    'pending status screen starts only after verification confirms pending',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final subscription = container.listen(paymentProvider, (_, _) {});
      addTearDown(subscription.close);

      final notifier = container.read(paymentProvider.notifier);
      notifier.goTo(PaymentFlowStep.installment);
      notifier.beginPayment();

      var state = container.read(paymentProvider);
      expect(state.step, PaymentFlowStep.installment);
      expect(state.isProcessing, isTrue);

      notifier.beginVerification();
      state = container.read(paymentProvider);
      expect(state.step, PaymentFlowStep.installment);
      expect(state.isProcessing, isTrue);

      notifier.setPending(message: 'Still confirming');
      state = container.read(paymentProvider);
      expect(state.step, PaymentFlowStep.processing);
      expect(state.isPending, isTrue);
    },
  );

  test('canceling checkout returns to the installment summary', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final subscription = container.listen(paymentProvider, (_, _) {});
    addTearDown(subscription.close);

    final notifier = container.read(paymentProvider.notifier);
    notifier.goTo(PaymentFlowStep.installment);
    notifier.beginPayment();
    notifier.cancelPayment();

    final state = container.read(paymentProvider);
    expect(state.step, PaymentFlowStep.installment);
    expect(state.status, PaymentStatus.idle);
  });
}
