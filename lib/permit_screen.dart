import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'inspector/log_store.dart';
import 'inspector/snippets.dart' as js;
import 'purchase_runner.dart';

/// Loads the UW T2 permit portal in a WebView, overlays an inspector console
/// for capturing the DOM, and drives a one-tap purchase via [PurchaseRunner].
class PermitScreen extends StatefulWidget {
  const PermitScreen({super.key});

  @override
  State<PermitScreen> createState() => _PermitScreenState();
}

class _PermitScreenState extends State<PermitScreen> {
  late final WebViewController _controller;
  final LogStore _log = LogStore();
  late final PurchaseRunner _runner;
  bool _logOpen = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'parkinatorBridge',
        onMessageReceived: (message) => _log.addBridgeMessage(message.message),
      );
    _runner = PurchaseRunner(
      controller: _controller,
      log: _log,
      onUrlChanged: (_) {},
    );
    _controller.setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (url) {
          _runner.onPageFinished(url);
          // Auto-start the UW NetID sign-in flow when the portal loads and the
          // session has expired, so the user doesn't tap LOGIN manually.
          if (url.contains('/Account/Portal')) {
            _runner.maybeAutoSignIn();
          }
        },
      ),
    );
    _controller.loadRequest(
      Uri.parse('https://uwts.t2hosted.com/Account/Portal'),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Parkinator'),
        actions: [
          IconButton(
            tooltip: 'Inspect DOM',
            icon: const Icon(Icons.search),
            onPressed: () => _controller.runJavaScript(js.domDump),
          ),
          IconButton(
            tooltip: 'Copy log',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final n = (await _log.copyAll()).split('\n').length;
              messenger.showSnackBar(
                SnackBar(content: Text('Copied $n log lines')),
              );
            },
          ),
          IconButton(
            tooltip: 'Clear log',
            icon: const Icon(Icons.delete_outline),
            onPressed: _log.clear,
          ),
          IconButton(
            tooltip: _logOpen ? 'Hide log' : 'Show log',
            icon: Icon(_logOpen ? Icons.expand_more : Icons.expand_less),
            onPressed: () => setState(() => _logOpen = !_logOpen),
          ),
        ],
      ),
      floatingActionButton: ListenableBuilder(
        listenable: _runner,
        builder: (context, _) {
          return FloatingActionButton.extended(
            onPressed: _runner.isRunning ? null : _runner.run,
            icon: const Icon(Icons.local_parking),
            label: Text(
              _runner.isRunning
                  ? (_runner.currentStep.isEmpty
                      ? 'Working…'
                      : 'Working: ${_runner.currentStep}')
                  : 'Buy today’s permit',
            ),
          );
        },
      ),
      body: Column(
        children: [
          Expanded(child: WebViewWidget(controller: _controller)),
          if (_logOpen)
            SizedBox(
              height: 220,
              child: ListenableBuilder(
                listenable: _log,
                builder: (context, _) {
                  final lines = _log.lines;
                  return ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.all(8),
                    itemCount: lines.length,
                    itemBuilder: (context, i) {
                      final line = lines[lines.length - 1 - i];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: SelectableText(
                          line,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
