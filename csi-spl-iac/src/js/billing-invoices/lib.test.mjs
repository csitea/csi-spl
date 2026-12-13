// node --test of lib.mjs (spec 123 section 15): the window, the date forms and
// the row choice, on synthetic rows. No browser, no login, no network.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { windowStart, parseDocDate, selectRows, maskId, failLine, htmlText, isNotFound, navEntries, pickInvoicesEntry, onHost } from './lib.mjs';

test('windowStart: 12 months back, the day clamped to the month', () => {
  assert.equal(windowStart('2026-11-10', 12), '2025-11-10');
  assert.equal(windowStart('2026-01-05', 1), '2025-12-05');
  assert.equal(windowStart('2026-03-31', 1), '2026-02-28');
  assert.throws(() => windowStart('10.11.2026', 12));
});

test('parseDocDate: the console forms, invalid dates refused', () => {
  assert.equal(parseDocDate('Invoice 2026-10-31 EUR'), '2026-10-31');
  assert.equal(parseDocDate('Oct 31, 2026 Invoice'), '2026-10-31');
  assert.equal(parseDocDate('31 Oct 2026 Invoice'), '2026-10-31');
  assert.equal(parseDocDate('31.10.2026 Invoice'), '2026-10-31');
  assert.equal(parseDocDate('Feb 30, 2026'), null);
  assert.equal(parseDocDate('no date here'), null);
});

test('selectRows: invoices in the window only, named by date and number', () => {
  const rows = [
    'Date Type Number Amount',
    'Nov 1, 2026 Invoice 5123456789 EUR 1,254.00',
    'Oct 1, 2026 Invoice EUR 980.00',
    'Oct 15, 2026 Payment 5123456790 EUR 980.00',
    'Oct 15, 2026 Payment receipt for invoice 5123456791',
    'Nov 1, 2025 Invoice 5100000001 EUR 10.00',
    'Dec 1, 2025 Invoice 5100000002 EUR 12.00',
    'Dec 1, 2026 Invoice 5100000003 EUR 1.00',
  ];
  assert.deepEqual(selectRows(rows, '2026-11-10', 12), [
    { index: 1, date: '2026-11-01', file: '2026-11-01-5123456789.pdf' },
    { index: 2, date: '2026-10-01', file: '2026-10-01-row-2.pdf' },
    { index: 6, date: '2025-12-01', file: '2025-12-01-5100000002.pdf' },
  ]);
});

test('selectRows CONTROL: a wider window takes the older invoice too', () => {
  const rows = ['Nov 1, 2025 Invoice 5100000001'];
  assert.equal(selectRows(rows, '2026-11-10', 12).length, 0);
  assert.equal(selectRows(rows, '2026-11-10', 13).length, 1);
});

test('maskId / failLine: the id masked to its last 4 (SPL-5810)', () => {
  assert.equal(maskId('0A1B2C-3D4E5F-6A7B8C'), 'XXXXXX-XXXXXX-XX7B8C');
  assert.equal(failLine('0A1B2C-3D4E5F-6A7B8C', 'x'), 'FATAL XXXXXX-XXXXXX-XX7B8C: x');
});

test('isNotFound: the console not-found page, not a page that mentions it', () => {
  assert.equal(isNotFound('<h1>URL not found</h1><p>Check the URL</p>'), true);
  assert.equal(isNotFound('<p>The requested URL was not found on this server.</p>'), true);
  assert.equal(isNotFound('<h1>Invoices</h1><script>"URL not found"</script>'), false);
  assert.equal(isNotFound('<h1>Overview</h1>'), false);
});

test('navEntries + pickInvoicesEntry: Invoices first, else Payment status, else null', () => {
  const nav = navEntries('<a href="/b/1">Overview</a><a aria-label="Payment status" href="/b/1/ps"><i></i></a><a href="/b/1/inv?o=0&amp;x=1"><span>Invoices</span></a>');
  assert.deepEqual(pickInvoicesEntry(nav), { label: 'Invoices', href: '/b/1/inv?o=0&x=1' });
  assert.deepEqual(pickInvoicesEntry(nav.filter((e) => e.label !== 'Invoices')), { label: 'Payment status', href: '/b/1/ps' });
  assert.equal(pickInvoicesEntry(navEntries('<a href="/b/1/documents">Documents</a><a href="/b/1">Invoices overview</a>')), null);
  assert.equal(htmlText('<p>a&nbsp;&amp; <b>b</b></p>'), 'a & b');
});

test('onHost: the hostname itself, never a prefix, a suffix or a match inside the URL (SPL-7841)', () => {
  assert.equal(onHost('https://console.cloud.google.com/billing/1', 'console.cloud.google.com'), true);
  assert.equal(onHost('https://console.cloud.google.com.evil.example/', 'console.cloud.google.com'), false);
  assert.equal(onHost('https://evil.example/?next=https://payments.google.com/', 'payments.google.com'), false);
  assert.equal(onHost('https://xpayments.google.com/', 'payments.google.com'), false);
  assert.equal(onHost('https://payments.google.com/doc', 'payments.google.com'), true);
  assert.equal(onHost('', 'payments.google.com'), false);
  assert.equal(onHost('about:blank', 'payments.google.com'), false);
});
