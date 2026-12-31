import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/theme/app_theme.dart';
import 'nith_result_scraper.dart';
import 'result_api_service.dart';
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
  Timer? _extractTimer;
  int _progress = 0;
  bool _busy = false;
  bool _cached = false; // prevents duplicate submissions per WebView session
  bool _submitting = false;
  bool _submittedToCache = false;
  bool _handledInvalidRoll = false;

  @override
  void dispose() {
    _extractTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'ResultExtractor',
        onMessageReceived: (message) async {
          if (_handledInvalidRoll) return;
          var acquiredSubmitLock = false;
          try {
            final data = jsonDecode(message.message) as Map<String, dynamic>;
            if (data['status'] == 'invalid_roll') {
              _handleInvalidRoll();
              return;
            }
            if (_submitting || _cached) return;
            _submitting = true;
            acquiredSubmitLock = true;
            data['rollNo'] = widget.rollNumber;
            final ok = await ResultApiService.submitToCache(data);
            if (ok) {
              if (mounted) {
                setState(() {
                  _cached = true;
                  _submittedToCache = true;
                });
              }
            } else {
              if (mounted) setState(() => _cached = false);
            }
          } catch (e) {
            if (mounted) setState(() => _cached = false);
            debugPrint('ResultExtractor decode error: $e');
          } finally {
            if (acquiredSubmitLock) _submitting = false;
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (mounted) setState(() => _progress = progress);
          },
          onPageFinished: (_) async {
            if (_cached || _handledInvalidRoll) return; // already handled this session
            await _chooseYearLink();
            if (!mounted || _handledInvalidRoll) return;
            // Give the page a moment to render the result table after form submission
            _extractTimer?.cancel();
            _extractTimer = Timer(const Duration(milliseconds: 1500), () {
              if (mounted && !_cached && !_handledInvalidRoll) {
                unawaited(_extractAndCache());
              }
            });
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.initialUrl));
  }

  void _handleInvalidRoll() {
    if (_handledInvalidRoll || !mounted) return;
    _handledInvalidRoll = true;
    _extractTimer?.cancel();
    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            side: BorderSide(
              color: Theme.of(dialogContext).colorScheme.outlineVariant,
            ),
          ),
          title: const Text('Invalid roll number'),
          content: const Text(NithResultScraper.invalidRollNumberMessage),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Okay'),
            ),
          ],
        ),
      ).whenComplete(() {
        if (mounted) {
          Navigator.of(context).pop(_submittedToCache);
        }
      }),
    );
  }

  Future<void> _chooseYearLink() async {
    final yearJs = jsonEncode(widget.year);
    final rollJs = jsonEncode(widget.rollNumber);
    // The official portal renders these as links. Clicking the matching link
    // first lets the portal display the correct result form for this batch.
    await _controller.runJavaScript('''
      (() => {
        const pageText = ((document.title || '') + ' ' + (document.body?.innerText || ''))
          .replace(/\\s+/g, ' ')
          .toLowerCase();
        if (pageText.includes('kindly check the roll number') ||
            pageText.includes('try again with correct roll number') ||
            pageText.includes('roll number problem')) {
          ResultExtractor.postMessage(JSON.stringify({status: 'invalid_roll'}));
          return;
        }
        const wanted = ('start from ' + $yearJs).toLowerCase();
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
          field.value = $rollJs;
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

  Future<void> _extractAndCache() async {
    // Injects JS to extract structured data from the rendered DOM
    await _controller.runJavaScript('''
      (() => {
        try {
          // ── Helper: exact cell label match (prevents 'Father Name' matching 'Name') ──
          const getTextExact = (label) => {
            const lower = label.toLowerCase().replace(/\\s+/g, ' ');
            const tds = [...document.querySelectorAll('td, th')];
            const cell = tds.find(td => {
              const t = td.innerText.trim().toLowerCase().replace(/\\s+/g, ' ');
              return t === lower || t === lower + ':';
            });
            if (!cell) return '';
            const next = cell.nextElementSibling;
            if (next && next.innerText.trim()) return next.innerText.trim();
            return '';
          };
          // Fuzzy fallback for labels that may carry extra text
          const getTextFuzzy = (label) => {
            const lower = label.toLowerCase().replace(/\\s+/g, ' ');
            const tds = [...document.querySelectorAll('td, th')];
            const cell = tds.find(td => td.innerText.trim().toLowerCase().replace(/\\s+/g, ' ').startsWith(lower));
            if (!cell) return '';
            const next = cell.nextElementSibling;
            if (next && next.innerText.trim()) return next.innerText.trim();
            const text = cell.innerText.trim();
            if (text.includes(':')) return text.split(':').slice(1).join(':').trim();
            const labelRegex = new RegExp('^' + label.replace(/\\s+/g, '\\\\s+') + '\\\\s*', 'i');
            return text.replace(labelRegex, '').trim();
          };

          // ── Extract student name ──
          let name = '';
          const allTextLines = (document.body?.innerText || '').split('\\n').map(s => s.trim()).filter(Boolean);
          for (let i = 0; i < allTextLines.length; i++) {
            const upper = allTextLines[i].toUpperCase();
            if (upper.startsWith('STUDENT NAME') || upper.startsWith('NAME OF STUDENT')) {
               const parts = allTextLines[i].split(':');
               if (parts.length > 1 && parts[1].trim()) {
                  name = parts.slice(1).join(':').trim();
                  break;
               }
               // Check the next line if it doesn't have a colon value
               if (i + 1 < allTextLines.length) {
                  const nextUpper = allTextLines[i+1].toUpperCase();
                  if (!/^(FATHER|MOTHER|ROLL|SEMESTER|BRANCH|PROGRAMME|SUBJECT|COURSE)/.test(nextUpper)) {
                     name = allTextLines[i+1];
                     break;
                  }
               }
            }
          }
          
          if (!name) {
            name = getTextExact('NAME') || getTextExact('Name');
          }

          // ── Extract semester: find highest "Semester S0X" on the page ──
          const semPatterns = (document.body?.innerText || '').match(/Semester[\\s\\n:-]*(?:S0?)?(\\d+)/gi) || [];
          let semester = 0;
          for (const sp of semPatterns) {
            const m = sp.match(/(\\d+)\$/);
            if (m) semester = Math.max(semester, parseInt(m[1]));
          }
          // Fallback: URL params
          if (!semester) {
            const urlParams = new URLSearchParams(window.location.search);
            const semParam = urlParams.get('sem') || urlParams.get('semester') || urlParams.get('s');
            if (semParam) semester = parseInt(semParam) || 0;
          }

          // ── Subjects & SGPI/CGPI: Extract sequentially per semester block ──
          const allCells = [...document.querySelectorAll('th, td')];
          const headerCells = allCells.filter(th => {
            const t = th.innerText.trim().toLowerCase();
            return t.includes('subject code') || t.includes('course code') ||
                   t.includes('course no') || t.includes('sub. code');
          });

          const allTrs = [...document.querySelectorAll('tr')];
          const headerRows = [...new Set(headerCells.map(c => c.closest('tr')))].filter(Boolean);

          const pastSemesters = [];
          
          for (let idx = 0; idx < headerRows.length; idx++) {
             const headerRow = headerRows[idx];
             const tableSubjects = [];
             const startTrIdx = allTrs.indexOf(headerRow);
             const endTrIdx = idx + 1 < headerRows.length ? allTrs.indexOf(headerRows[idx + 1]) : allTrs.length;
             
             // 1. Find Semester Number by walking backwards through all global rows
             let lastSem = 0;
             for (let i = startTrIdx - 1; i >= 0; i--) {
                if (idx > 0 && i < allTrs.indexOf(headerRows[idx - 1])) break; // Don't bleed into previous semester
                const txt = allTrs[i].textContent || '';
                const m = txt.match(/Sem(?:ester)?[\\s\\n:-]*(?:S0?)?(\\d+)/i);
                if (m) {
                   lastSem = parseInt(m[1]);
                   break;
                }
             }
             
             // 2. Determine column indices
             const hdrs = [...headerRow.querySelectorAll('th, td')].map(h => h.innerText.trim().toLowerCase());
             const ci  = Math.max(0, hdrs.findIndex(h => h.includes('sub. code') || h.includes('course code') || h.includes('subject code')));
             const ni  = Math.max(0, hdrs.findIndex(h => h === 'subject' || h.includes('subject name') || h.includes('course name')));
             const pi  = Math.max(0, hdrs.findIndex(h => h === 'sub point' || h.includes('credit') || (h.includes('point') && !h.includes('grade'))));
             const gi  = Math.max(0, hdrs.findIndex(h => h === 'grade'));
             const gpi = Math.max(0, hdrs.findIndex(h => h === 'sub gp' || h === 'grade point' || (h.includes('gp') && !h.includes('cgp'))));

             // 3. Walk forward using the global allTrs list
             let tableSgpa = 0;
             let tableCgpa = 0;
             
             for (let i = startTrIdx + 1; i < endTrIdx; i++) {
                const currRow = allTrs[i];
                const txt = currRow.textContent.toUpperCase();
                
                // Check if this row is the summary row containing SGPI/CGPI
                if (txt.includes('SGP') || txt.includes('CGP')) {
                   const cells = [...currRow.querySelectorAll('td, th')].map(c => c.textContent.trim().toUpperCase());
                   
                   const sIdx = cells.findIndex(c => c.includes('SGP') && !c.includes('TOTAL'));
                   if (sIdx !== -1) {
                      let valCell = '';
                      for (let j = sIdx; j < Math.min(sIdx + 3, cells.length); j++) {
                         if (/[0-9]/.test(cells[j])) { valCell = cells[j]; break; }
                      }
                      const matches = valCell.match(/([0-9]+(\\.[0-9]+)?)/g);
                      if (matches) {
                         const v = parseFloat(matches[matches.length - 1]);
                         if (v > 0 && v <= 10) tableSgpa = v;
                      }
                   }

                   const cIdx = cells.findIndex(c => c.includes('CGP') && !c.includes('TOTAL'));
                   if (cIdx !== -1) {
                      let valCell = '';
                      for (let j = cIdx; j < Math.min(cIdx + 3, cells.length); j++) {
                         if (/[0-9]/.test(cells[j])) { valCell = cells[j]; break; }
                      }
                      const matches = valCell.match(/([0-9]+(\\.[0-9]+)?)/g);
                      if (matches) {
                         const v = parseFloat(matches[matches.length - 1]);
                         if (v > 0 && v <= 10) tableCgpa = v;
                      }
                   }
                } else {
                   // Parse subject row (keep mixed th/td cells so column indices stay aligned)
                   const cells = [...currRow.querySelectorAll('td, th')];
                   if (cells.length > 0 && cells.every(c => c.tagName === 'TH')) continue;
                   if (cells.length > Math.max(ci, ni, gi)) {
                      const code  = cells[ci]?.textContent.trim() || '';
                      const sname = cells[ni]?.textContent.trim() || '';
                      if (code && sname && !/^(subject|course|#|sl\\.?\\s*no|sr)/i.test(code)) {
                         tableSubjects.push({
                            subjectCode: code,
                            subjectName: sname,
                            credits:     parseFloat(cells[pi]?.textContent.trim()) || 0,
                            grade:       cells[gi]?.textContent.trim() || 'N/A',
                            gradePoints: parseFloat(cells[gpi]?.textContent.trim()) || 0,
                         });
                      }
                   }
                }
             }
             
             // 4. Mathematical fallback for SGPA if text extraction failed or was missing
             if (tableSgpa === 0 && tableSubjects.length > 0) {
                 let tc = 0; let tp = 0;
                 for (const sub of tableSubjects) { tc += sub.credits; tp += sub.gradePoints; }
                 if (tc > 0) tableSgpa = parseFloat((tp / tc).toFixed(2));
             }

             pastSemesters.push({
                semester: lastSem || (idx + 1),
                sgpa: tableSgpa,
                cgpa: tableCgpa,
                subjects: tableSubjects
             });
          }
          
          // Determine overall latest CGPA, SGPA, and semester for the top-level result
          const sortedSems = [...pastSemesters].sort((a, b) => a.semester - b.semester);
          const latestSemData = sortedSems.length > 0 ? sortedSems[sortedSems.length - 1] : null;
          const resolvedSemester = (latestSemData && latestSemData.semester > 0)
            ? latestSemData.semester
            : semester;
          let cgpa = latestSemData ? latestSemData.cgpa : 0;
          const finalSgpa = latestSemData ? latestSemData.sgpa : 0;
          const subjects = latestSemData ? latestSemData.subjects : [];
          if (cgpa === 0 && finalSgpa > 0 && sortedSems.length === 1 && resolvedSemester === 1) {
            cgpa = finalSgpa;
          }
          const cgpaLooksCorrupt = sortedSems.length > 1 && cgpa === 0 && finalSgpa > 0;
            
          // ── DEBUG: log everything so we can diagnose ──
          console.log("=== ResultExtractor DEBUG ===");
          console.log("URL:", window.location.href);
          console.log("Name found:", name);
          console.log("CGPA:", cgpa, "SGPA:", finalSgpa, "Semester:", resolvedSemester);
          console.log("Header cells found:", headerCells.length);

          if (name && pastSemesters.length > 0 && subjects.length > 0 && !cgpaLooksCorrupt) {
            console.log("✅ Sending to ResultExtractor channel");
            ResultExtractor.postMessage(JSON.stringify({
              name, cgpa, sgpa: finalSgpa, semester: resolvedSemester, subjects, pastSemesters
            }));
          } else {
            console.log("❌ Not sending: name='" + name + "' semesters=" + pastSemesters.length + " corrupt=" + cgpaLooksCorrupt);
          }
        } catch (e) {
          console.log("ResultExtractor error:", e.toString());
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
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        Navigator.of(context).pop(_submittedToCache);
      }
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text('${widget.year} batch result'),
        actions: [
          IconButton(
            tooltip: 'Reload & re-scan page',
            onPressed: () {
              setState(() => _cached = false);
              _controller.reload();
            },
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Download as PDF',
            onPressed: _busy ? null : _saveAsPdf,
            icon: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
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
    ),
  );
}
