import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';

/// Runs [action] behind a blocking progress dialog, translating known
/// pdf_manipulator failures into friendly messages. Returns the result, or
/// `null` if it failed or was cancelled (a SnackBar explains why).
Future<T?> runPdfTask<T>(
  BuildContext context,
  Future<T> Function() action, {
  String message = 'Working…',
}) async {
  if (!context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        PopScope(canPop: false, child: _BusyDialog(message: message)),
  );
  navigator.push(route);
  T? result;
  String? error;
  try {
    result = await action();
  } on PdfPasswordRequired {
    error = 'This PDF is password-protected. Unlock it first.';
  } on PdfWrongPassword {
    error = 'Wrong password.';
  } on PdfCorrupted {
    error = 'This file is not a valid PDF.';
  } on PdfError catch (e) {
    error = e.message;
  } on ArgumentError catch (e) {
    error = e.message?.toString() ?? 'Check your selection and try again.';
  } on FileSystemException {
    error =
        'Could not read or save the file. Check storage space and pick the file again.';
  } catch (e) {
    error = 'Something went wrong: $e';
  } finally {
    // Remove this task's route only; another route may have been pushed above it.
    if (route.isActive && navigator.mounted) navigator.removeRoute(route);
  }
  if (error != null) {
    if (context.mounted && messenger.mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
    }
    return null;
  }
  return result;
}

class _BusyDialog extends StatelessWidget {
  final String message;
  const _BusyDialog({required this.message});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: Row(
        children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(width: 20),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}
