import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swarna_bindu/core/network/api_endpoints.dart';
import 'package:swarna_bindu/feature/screens/payments/data/models/payment_dues_model.dart';
import 'package:swarna_bindu/feature/screens/payments/presentation/viewmodels/payment_viewmodel.dart';

void main() {
  const scheme = DueSchemeModel(
    userSchemeId: 'scheme-1',
    schemeName: 'Test Scheme',
    monthlyInvestment: 15000,
    paidInstallments: 0,
    totalInstallments: 12,
    pendingDuesCount: 2,
    pendingAmount: 20,
    nextDueAmount: 12000,
    nextDueDate: null,
    status: 'ACTIVE',
    isMatured: false,
  );
  const dues = PaymentDuesModel(
    totalPendingAmount: 20,
    nextDueAmount: 10,
    nextDueDate: null,
    schemes: [
      scheme,
      DueSchemeModel(
        userSchemeId: 'scheme-2',
        schemeName: 'Overdue Scheme',
        monthlyInvestment: 15,
        paidInstallments: 1,
        totalInstallments: 12,
        pendingDuesCount: 1,
        pendingAmount: 15,
        nextDueAmount: 15,
        nextDueDate: null,
        status: 'OVERDUE',
        isMatured: false,
      ),
    ],
  );

  test('test amount overrides the normal scheme amount', () {
    const state = PaymentState(userSchemeId: 'scheme-1', dues: dues);

    expect(state.selectedAmount, 15000);
    expect(
      state.copyWith(testAmountOverride: 5).selectedAmount,
      EnvConfig.hdfcUatAmountOverrideEnabled ? 5 : 15000,
    );
  });

  test('production installment amounts use the scheme-defined amounts', () {
    const state = PaymentState(userSchemeId: 'scheme-1', dues: dues);

    expect(state.selectedAmount, 15000);
    expect(
      state
          .copyWith(installmentType: InstallmentType.pendingDues)
          .selectedAmount,
      20,
    );
    expect(
      state
          .copyWith(installmentType: InstallmentType.advancePayment)
          .selectedAmount,
      45000,
    );
  });

  test('clearing test amount restores the selected installment amount', () {
    const state = PaymentState(userSchemeId: 'scheme-1', dues: dues);

    final resetState = state
        .copyWith(testAmountOverride: 1)
        .copyWith(clearTestAmountOverride: true);

    expect(resetState.selectedAmount, 15000);
  });

  test('selecting an overdue scheme preserves the preset test amount', () {
    const state = PaymentState(
      userSchemeId: 'scheme-1',
      dues: dues,
      testAmountOverride: 1,
    );
    final selectedState = state.copyWith(userSchemeId: 'scheme-2');

    expect(selectedState.selectedScheme?.schemeName, 'Overdue Scheme');
    expect(selectedState.testAmountOverride, 1);
    expect(
      selectedState.selectedAmount,
      EnvConfig.hdfcUatAmountOverrideEnabled ? 1 : 15,
    );
    expect(
      selectedState.dues?.schemes.where((item) => item.isPayable),
      hasLength(2),
    );
  });

  test('test amount setter follows the HDFC UAT build flag', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final subscription = container.listen(paymentProvider, (_, _) {});
    addTearDown(subscription.close);

    final notifier = container.read(paymentProvider.notifier);
    if (EnvConfig.hdfcUatAmountOverrideEnabled) {
      notifier.selectTestAmount(1);
      expect(container.read(paymentProvider).testAmountOverride, 1);
    } else {
      expect(() => notifier.selectTestAmount(1), throwsStateError);
    }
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
