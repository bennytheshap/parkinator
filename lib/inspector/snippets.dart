// JavaScript snippets injected into the portal WebView.
//
// The bridge channel `parkinatorBridge` (registered on the controller) is
// how results come back to Dart: each snippet calls
// `parkinatorBridge.postMessage(JSON.stringify(...))`.

/// Auto-run on every `onPageFinished`. Captures the URL, title, and a short
/// list of clickable elements so the user can just click through the real
/// purchase flow and we record every step.
const String autoSummary = r'''
(function () {
  function pick(sel, n) {
    return Array.prototype.slice.call(document.querySelectorAll(sel))
      .map(function (e) {
        return {
          tag: e.tagName,
          id: e.id || null,
          name: e.name || null,
          text: (e.innerText || e.value || '').trim().slice(0, 60),
          href: e.href || null
        };
      })
      .filter(function (b) { return b.text || b.id || b.name; })
      .slice(0, n);
  }
  var payload = {
    type: 'page',
    url: location.href,
    title: document.title,
    buttons: pick('button, a, input[type=submit]', 40)
  };
  parkinatorBridge.postMessage(JSON.stringify(payload));
})();
''';

/// Run when the user taps "Inspect DOM". A richer dump of links, buttons,
/// selects (with their options), and non-submit inputs — enough to write
/// precise selectors for Stage B automation.
const String domDump = r'''
(function () {
  function pick(sel) {
    return Array.prototype.slice.call(document.querySelectorAll(sel))
      .map(function (e) {
        var o = {
          tag: e.tagName,
          id: e.id || null,
          name: e.name || null,
          type: e.type || null,
          text: (e.innerText || e.value || '').trim().slice(0, 80),
          href: e.href || null
        };
        if (e.tagName === 'SELECT') {
          o.options = Array.prototype.slice.call(e.options)
            .map(function (op) { return op.value + ':' + op.text; });
        }
        return o;
      });
  }
  var payload = {
    type: 'dump',
    url: location.href,
    links: pick('a'),
    buttons: pick('button, input[type=submit], input[type=button]'),
    selects: pick('select'),
    inputs: pick('input:not([type=submit]):not([type=button])')
  };
  parkinatorBridge.postMessage(JSON.stringify(payload));
})();
''';
