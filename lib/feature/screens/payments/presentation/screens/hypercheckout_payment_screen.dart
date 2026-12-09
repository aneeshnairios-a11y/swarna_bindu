import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hypersdkflutter/hypersdkflutter.dart';

class HyperCheckoutResult {
  const HyperCheckoutResult({
    required this.status,
    this.errorMessage,
  });

  final String status;
  final String? errorMessage;

  bool get isUserBackPressed => status.toLowerCase() == 'backpressed';
}

class HyperCheckoutPaymentScreen extends StatefulWidget {
  const HyperCheckoutPaymentScreen({
    super.key,
    required this.sdkPayload,
  });

  final Map<String, dynamic> sdkPayload;

  @override
  State<HyperCheckoutPaymentScreen> createState() =>
      _HyperCheckoutPaymentScreenState();
}

class _HyperCheckoutPaymentScreenState
    extends State<HyperCheckoutPaymentScreen> {
  final HyperSDK _hyperSDK = HyperSDK();

  bool _isLaunching = true;
  bool _canPop = false;
  bool _hasCompleted = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_openPaymentPage());
    });
  }

  Future<void> _openPaymentPage() async {
    if (!mounted || _hasCompleted) return;

    setState(() {
      _isLaunching = true;
      _errorMessage = null;
    });

    try {
      await _hyperSDK.openPaymentPage(widget.sdkPayload, _handleSdkCallback);
    } on PlatformException catch (error) {
      _showLaunchError(
        error.message ?? 'Unable to open the secure payment page.',
      );
    } on MissingPluginException {
      _showLaunchError(
        'The payment SDK is not available on this device. Please try again later.',
      );
    }
  }

  void _handleSdkCallback(MethodCall methodCall) {
    if (methodCall.method == 'hide_loader') {
      if (mounted) setState(() => _isLaunching = false);
      return;
    }
    if (methodCall.method != 'process_result' || _hasCompleted) return;

    try {
      final arguments = _decodeArguments(methodCall.arguments);
      final payload = arguments['payload'];
      final payloadMap = payload is Map
          ? Map<String, dynamic>.from(payload)
          : const <String, dynamic>{};
      final status =
          (payloadMap['status'] ?? arguments['status'])?.toString().trim() ??
          '';

      _finish(
        HyperCheckoutResult(
          status: status.isEmpty ? 'unknown' : status,
        ),
      );
    } on FormatException catch (error) {
      _finish(
        HyperCheckoutResult(
          status: 'unknown',
          errorMessage: error.message,
        ),
      );
    } on TypeError {
      _finish(
        const HyperCheckoutResult(
          status: 'unknown',
          errorMessage: 'The payment SDK returned an unreadable result.',
        ),
      );
    }
  }

  Map<String, dynamic> _decodeArguments(dynamic rawArguments) {
    if (rawArguments is Map) {
      return Map<String, dynamic>.from(rawArguments);
    }
    if (rawArguments is String) {
      final decoded = jsonDecode(rawArguments);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    throw const FormatException('The payment SDK returned an invalid result.');
  }

  Future<void> _handleBackPress() async {
    if (_hasCompleted) return;

    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final handled = await _hyperSDK.onBackPress();
        if (handled.toLowerCase() == 'true') return;
      } on PlatformException catch (error) {
        debugPrint('HyperSDK back-press handling failed: ${error.message}');
      } on MissingPluginException catch (error) {
        debugPrint('HyperSDK back-press handling unavailable: $error');
      }
    }

    _finish(const HyperCheckoutResult(status: 'user_aborted'));
  }

  void _showLaunchError(String message) {
    if (!mounted || _hasCompleted) return;
    setState(() {
      _isLaunching = false;
      _errorMessage = message;
    });
  }

  void _finish(HyperCheckoutResult result) {
    if (_hasCompleted || !mounted) return;
    _hasCompleted = true;
    _hyperSDK.dispose();
    setState(() => _canPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Navigator.of(context).pop<HyperCheckoutResult>(result);
      }
    });
  }

  @override
  void dispose() {
    _hyperSDK.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<HyperCheckoutResult>(
      canPop: _canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBackPress());
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Secure payment'),
          leading: IconButton(
            onPressed: () => unawaited(_handleBackPress()),
            icon: const Icon(Icons.close),
            tooltip: 'Cancel payment',
          ),
        ),
        body: Center(
          child: _errorMessage == null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isLaunching)
                      const CircularProgressIndicator()
                    else
                      const Icon(Icons.lock_outline, size: 36),
                    const SizedBox(height: 16),
                    const Text('Opening HDFC SmartGateway...'),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: Colors.red,
                        size: 44,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _errorMessage!,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => unawaited(_openPaymentPage()),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
