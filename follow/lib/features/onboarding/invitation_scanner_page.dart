import 'package:flutter/material.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class InvitationScannerPage extends StatefulWidget {
  const InvitationScannerPage({super.key});

  @override
  State<InvitationScannerPage> createState() => _InvitationScannerPageState();
}

class _InvitationScannerPageState extends State<InvitationScannerPage> {
  bool _handled = false;

  void _capture(BarcodeCapture capture) {
    if (_handled) return;
    String? value;
    for (final barcode in capture.barcodes) {
      if (barcode.rawValue != null && barcode.rawValue!.trim().isNotEmpty) {
        value = barcode.rawValue!.trim();
        break;
      }
    }
    if (value == null) return;
    _handled = true;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context).get('scanInvitationQr')),
      ),
      body: MobileScanner(onDetect: _capture),
    );
  }
}
