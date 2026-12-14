import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Commands issued from the menu bar / global shortcuts that are carried out
/// by a widget elsewhere in the tree (the active editor or the preview panel).
enum AppCommand { undo, redo, compile }

/// A single dispatched [AppCommand]. [seq] makes every dispatch a distinct
/// state so listeners fire even when the same command is sent twice in a row.
class AppCommandRequest {
  final AppCommand command;
  final int seq;

  const AppCommandRequest(this.command, this.seq);
}

class AppCommandNotifier extends Notifier<AppCommandRequest?> {
  int _seq = 0;

  @override
  AppCommandRequest? build() => null;

  void send(AppCommand command) {
    state = AppCommandRequest(command, ++_seq);
  }
}

final appCommandProvider =
    NotifierProvider<AppCommandNotifier, AppCommandRequest?>(
      AppCommandNotifier.new,
    );
