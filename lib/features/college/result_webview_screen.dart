import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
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
  int _progress = 0;
  bool _busy = false;
  bool _cached = false; // prevents duplicate submissions per WebView session

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'ResultExtractor',
        onMessageReceived: (message) {
          try {
            print('🟢 [ResultExtractor] Received JS message!');
            final data = jsonDecode(message.message) as Map<String, dynamic>;
            data['rollNo'] = widget.rollNumber;
            print('🟢 [ResultExtractor] Data parsed successfully. Sending to backend...');
            setState(() => _cached = true); // stop future re-submissions
            ResultApiService.submitToCache(data);
          } catch (e) {
            print('🔴 [ResultExtractor] Error decoding message: $e');
          }
        },

      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) => setState(() => _progress = progress),
          onPageFinished: (_) async {
            if (_cached) return; // already submitted this session
            await _chooseYearLink();
            // Give the page a moment to render the result table after form submission
            Future.delayed(const Duration(milliseconds: 1500), _extractAndCache);
          },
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

          // ── Extract CGPA from body text line scan ──
          // The NITH page structure (innerText) is:
          //   "CGPI"        ← standalone label line
          //   "158/20=7.9"  ← value line (or just "7.9")
          //   "CGPI TOTAL"  ← next label
          // There are multiple CGPI entries (one per semester); the LAST is the cumulative CGPA.
          const allBodyLines = (document.body?.innerText || '').split('\\n')
            .map(s => s.trim()).filter(Boolean);
          const allCgpiValues = [];
          const allSgpiValues = [];
          for (let i = 0; i < allBodyLines.length; i++) {
            const lineUp = allBodyLines[i].toUpperCase();
            const isCgpi = lineUp === 'CGPI';
            const isSgpi = lineUp === 'SGPI';
            if (isCgpi || isSgpi) {
              // Scan next few lines for a decimal ≤ 10
              for (let j = i + 1; j < Math.min(i + 6, allBodyLines.length); j++) {
                const candidate = allBodyLines[j];
                if (/^(CGPI|SGPI|CGPA|SGPA|CGPI TOTAL|SGPI TOTAL)/i.test(candidate)) break;
                // "158/20=7.9" or "158/20+7.9" or just "7.9"
                const m = candidate.match(/[=+]([0-9]+\\.[0-9]+)/) ||
                          candidate.match(/^([0-9]+\\.[0-9]+)\$/);
                if (m) {
                  const v = parseFloat(m[1]);
                  if (v > 0 && v <= 10) {
                    if (isCgpi) allCgpiValues.push(v);
                    else        allSgpiValues.push(v);
                    break;
                  }
                }
              }
            }
          }
          // Last CGPI = cumulative CGPA; First SGPI of the latest semester = SGPA
          const cgpa = allCgpiValues.length > 0 ? allCgpiValues[allCgpiValues.length - 1] : 0;
          const sgpaFromPage = allSgpiValues.length > 0 ? allSgpiValues[allSgpiValues.length - 1] : 0;

          console.log('CGPI values per semester:', JSON.stringify(allCgpiValues));
          console.log('SGPI values per semester:', JSON.stringify(allSgpiValues));

          // ── Extract semester: find highest "Semester S0X" on the page ──
          const semPatterns = (document.body?.innerText || '').match(/Semester[\\s\\n:-]*S0?(\\d+)/gi) || [];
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

          // ── Subjects: extract from EVERY semester table ──
          const allSemestersSubjects = [];
          const allCells = [...document.querySelectorAll('th, td')];
          // Find all header cells containing "subject code" (identifies a subject table)
          const headerCells = allCells.filter(th => {
            const t = th.innerText.trim().toLowerCase();
            return t.includes('subject code') || t.includes('course code') ||
                   t.includes('course no') || t.includes('sub. code');
          });

          for (const headerCell of headerCells) {
            const tableSubjects = [];
            const table = headerCell.closest('table');
            if (table) {
              const headerRow = headerCell.closest('tr');
              const hdrs = [...headerRow.querySelectorAll('th, td')].map(h => h.innerText.trim().toLowerCase());

              const codeIdx    = hdrs.findIndex(h => h.includes('subject code') || h.includes('course code') || h.includes('sub. code'));
              const nameIdx    = hdrs.findIndex(h => h === 'subject' || h.includes('subject name') || h.includes('course name'));
              const creditsIdx = hdrs.findIndex(h => h === 'sub point' || h.includes('credit') || (h.includes('point') && !h.includes('grade')));
              const gradeIdx   = hdrs.findIndex(h => h === 'grade');
              const gpIdx      = hdrs.findIndex(h => h === 'sub gp' || h === 'grade point' || (h.includes('gp') && !h.includes('cgp')));

              const ci  = codeIdx    >= 0 ? codeIdx    : 2;
              const ni  = nameIdx    >= 0 ? nameIdx    : 1;
              const pi  = creditsIdx >= 0 ? creditsIdx : 3;
              const gi  = gradeIdx   >= 0 ? gradeIdx   : 4;
              const gpi = gpIdx      >= 0 ? gpIdx      : 5;

              const rows = [...table.querySelectorAll('tr')];
              for (let i = 1; i < rows.length; i++) {
                const cells = rows[i].querySelectorAll('td');
                if (cells.length > Math.max(ci, ni, gi)) {
                  const code  = cells[ci]?.innerText.trim() || '';
                  const sname = cells[ni]?.innerText.trim() || '';
                  if (code && sname && !/^(subject|course|#|sl\.?\s*no)/i.test(code)) {
                    tableSubjects.push({
                      subjectCode: code,
                      subjectName: sname,
                      credits:     parseFloat(cells[pi]?.innerText.trim()) || 0,
                      grade:       cells[gi]?.innerText.trim() || 'N/A',
                      gradePoints: parseFloat(cells[gpi]?.innerText.trim()) || 0,
                    });
                  }
                }
              }
            }
            allSemestersSubjects.push(tableSubjects);
          }
          
          // The subjects for the current (latest) semester are in the last table
          const subjects = allSemestersSubjects.length > 0 ? allSemestersSubjects[allSemestersSubjects.length - 1] : [];

          // ── Mathematical Fallback for SGPA ──
          // If the page doesn't have SGPA in an extractable format, we can compute it perfectly
          // from the subjects (which we successfully parsed!)
          let finalSgpa = sgpaFromPage;
          if (finalSgpa === 0 && subjects.length > 0) {
            let totalCredits = 0;
            let totalEarnedPoints = 0;
            for (const sub of subjects) {
              totalCredits += sub.credits;
              totalEarnedPoints += sub.gradePoints; // NITH stores total points here
            }
            if (totalCredits > 0) {
              finalSgpa = parseFloat((totalEarnedPoints / totalCredits).toFixed(2));
              console.log('computed SGPA mathematically:', finalSgpa);
            }
          }

          // ── DEBUG: log everything so we can diagnose ──
          console.log("=== ResultExtractor DEBUG ===");
          console.log("URL:", window.location.href);
          console.log("Title:", document.title);
          console.log("Name found:", name);
          console.log("CGPA:", cgpa, "SGPA:", finalSgpa, "Semester:", semester);
          console.log("Subjects found:", subjects.length);
          console.log("Header cell found:", headerCell ? headerCell.innerText : "NONE");
          if (subjects.length === 0) {
            // Dump all table headers to help diagnose
            const allTh = [...document.querySelectorAll('th')].map(t => t.innerText.trim()).filter(Boolean);
            console.log("All TH cells:", JSON.stringify(allTh.slice(0, 30)));
          }

          if (name && subjects.length > 0) {
            console.log("✅ Sending to ResultExtractor channel");
            
            // Build past semesters array
            const pastSemesters = [];
            const maxSems = Math.min(allCgpiValues.length, allSgpiValues.length);
            for (let i = 0; i < maxSems; i++) {
              pastSemesters.push({
                semester: i + 1,
                cgpa: allCgpiValues[i],
                sgpa: allSgpiValues[i],
                // Assign the corresponding subject table if it exists
                subjects: i < allSemestersSubjects.length ? allSemestersSubjects[i] : []
              });
            }
            
            ResultExtractor.postMessage(JSON.stringify({
              name, cgpa, sgpa: finalSgpa, semester, subjects, pastSemesters
            }));
          } else {
            console.log("❌ Not sending: name='" + name + "' subjects=" + subjects.length);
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
