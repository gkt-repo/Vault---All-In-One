import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

class ResultWebViewScreen extends StatefulWidget {
  final String rollNumber;
  final String year;
  final String initialUrl;

  const ResultWebViewScreen({
    super.key,
    required this.rollNumber,
    required this.year,
    required this.initialUrl,
  });

  @override
  State<ResultWebViewScreen> createState() => _ResultWebViewScreenState();
}

class _ResultWebViewScreenState extends State<ResultWebViewScreen> {
  static const _resultPdfChannel = MethodChannel(
    'com.gulshan.allinone/result_pdf',
  );
  late final WebViewController _controller;
  int _progress = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) => setState(() => _progress = progress),
          onPageFinished: (_) => _chooseYearLink(),
        ),
      )
      ..loadRequest(Uri.parse(widget.initialUrl));
  }

  Future<void> _chooseYearLink() async {
    final year = widget.year;
    final roll = widget.rollNumber;
    // The official portal renders these as links. Clicking the matching link
    // first lets the portal display the correct result form for this batch.
    await _controller.runJavaScript('''
      (() => {
        const wanted = 'start from $year'.toLowerCase();
        const link = [...document.querySelectorAll('a')].find(a =>
          a.innerText.toLowerCase().replace(/\\s+/g, ' ').includes(wanted));
        if (link && !link.dataset.allInOneSelected) {
          link.dataset.allInOneSelected = '1';
          link.click();
          return;
        }
        const fields = [...document.querySelectorAll('input')];
        const field = fields.find(input =>
          /roll|registration|enrol/i.test(input.name + ' ' + input.id + ' ' + input.placeholder));
        if (field && !field.value) {
          field.value = '$roll';
          field.dispatchEvent(new Event('input', {bubbles: true}));
          field.dispatchEvent(new Event('change', {bubbles: true}));
          const form = field.form || field.closest('form');
          const submit = form && [...form.querySelectorAll('button, input')].find(element =>
            /submit|view|result|search/i.test(element.innerText + ' ' + element.value + ' ' + element.id));
          if (submit) {
            setTimeout(() => submit.click(), 250);
          } else if (form && form.requestSubmit) {
            setTimeout(() => form.requestSubmit(), 250);
          }
        }
      })();
    ''');
  }

  Future<void> _saveAsPdf() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // The framework owns the callbacks used by a WebView print adapter.
      // Ask Android's supported print flow to render the page; its destination
      // picker includes "Save as PDF".
      await _resultPdfChannel.invokeMethod<void>('exportVisibleResultPdf');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create PDF: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('${widget.year} batch result'),
      actions: [
        IconButton(
          tooltip: 'Download as PDF',
          onPressed: _busy ? null : _saveAsPdf,
          icon: _busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.picture_as_pdf_outlined),
        ),
      ],
    ),
    body: Column(
      children: [
        if (_progress < 100) LinearProgressIndicator(value: _progress / 100),
        Expanded(child: WebViewWidget(controller: _controller)),
      ],
    ),
  );
}
