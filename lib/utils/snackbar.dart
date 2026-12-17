import 'package:flutter/material.dart';

void showAppSnackbar(BuildContext context, String message,
    {VoidCallback? onUndo}) {
  final scaffold = ScaffoldMessenger.of(context);
  scaffold.hideCurrentSnackBar();
  // Undo needs time to be read and reached.
  final duration = Duration(seconds: onUndo == null ? 3 : 6);

  final controller = scaffold.showSnackBar(
    SnackBar(
      content: Text(message),
      action: onUndo != null
          ? SnackBarAction(label: 'Desfazer', onPressed: onUndo)
          : null,
      behavior: SnackBarBehavior.floating,
      duration: duration,
    ),
  );

  // Closed by hand too: accessibility services keep a bar with an action open
  // for good.
  Future.delayed(duration, () {
    try {
      controller.close();
    } catch (_) {}
  });
}

/// The app's own reason for a refused write, or null when it has none.
String? failureReason(Object e) => switch (e) {
      StateError(:final message) => message,
      FormatException(:final message) => message,
      ArgumentError(:final message) => '$message',
      _ => null,
    };

/// Runs a form's save once: a second tap while it runs does nothing (UX-04),
/// and a refused write says why instead of failing silently (UX-08).
/// Returns whether the save finished.
Future<bool> saveOnce(State state, bool Function() busy,
    void Function(bool) setBusy, Future<void> Function() save,
    {String fallback =
        'Não foi possível salvar. Confira os dados e tente novamente.'}) async {
  if (busy()) return false;
  setBusy(true);
  try {
    await save();
    return true;
  } catch (e) {
    if (state.mounted) {
      ScaffoldMessenger.of(state.context)
          .showSnackBar(SnackBar(content: Text(failureReason(e) ?? fallback)));
    }
    return false;
  } finally {
    if (state.mounted) setBusy(false);
  }
}
