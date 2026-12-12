import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../thiran/money.dart';
import '../../../thiran/skills/contact_skill.dart';
import '../../../thiran/skills/invoice_skill.dart';
import '../../../thiran/skills/letter_skill.dart';
import '../../../thiran/skills/reminder_skill.dart';
import '../../../thiran/skills/spend_skill.dart';
import '../../../thiran/thiran_actions.dart';
import '../../../thiran/thiran_service.dart';
import 'thiran_text.dart';

/// The result of a skill, editable where the model may have misread, with
/// the actions that put it to use.
class ThiranResultView extends StatelessWidget {
  const ThiranResultView({
    super.key,
    required this.outcome,
    required this.actions,
  });

  final ThiranOutcome outcome;
  final ThiranActions actions;

  @override
  Widget build(BuildContext context) => switch (outcome) {
    InvoiceOutcome(:final invoice) => InvoiceView(
      invoice: invoice,
      actions: actions,
    ),
    SpendOutcome(:final txns) => SpendView(txns: txns, actions: actions),
    RemindersOutcome(:final reminders) => RemindersView(
      reminders: reminders,
      actions: actions,
    ),
    ContactOutcome(:final contact) => ContactView(
      contact: contact,
      actions: actions,
    ),
    LetterOutcome(:final letter) => LetterView(
      letter: letter,
      actions: actions,
    ),
  };
}

void _toast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// A paper-white sheet: what gets captured into the PDF.
class _Paper extends StatelessWidget {
  const _Paper({required this.boundaryKey, required this.child});

  final GlobalKey boundaryKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: boundaryKey,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black12),
          borderRadius: BorderRadius.circular(6),
        ),
        child: DefaultTextStyle(
          style: const TextStyle(
            color: Colors.black87,
            fontSize: 12,
            height: 1.4,
          ),
          child: child,
        ),
      ),
    );
  }
}

RenderRepaintBoundary? _boundary(GlobalKey key) =>
    key.currentContext?.findRenderObject() as RenderRepaintBoundary?;

// ---------------------------------------------------------------- invoice

class InvoiceView extends StatefulWidget {
  const InvoiceView({super.key, required this.invoice, required this.actions});

  final Invoice invoice;
  final ThiranActions actions;

  @override
  State<InvoiceView> createState() => _InvoiceViewState();
}

class _InvoiceViewState extends State<InvoiceView> {
  final _paper = GlobalKey();

  Future<void> _editItem(InvoiceItem item) async {
    final name = TextEditingController(text: item.name);
    final qty = TextEditingController(text: _num(item.qty));
    final price = TextEditingController(text: _num(item.price));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, 'Edit item', 'பொருளைத் திருத்து')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Item'),
            ),
            TextField(
              controller: qty,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Qty'),
            ),
            TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Rate ₹'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
          ),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        item.name = name.text.trim();
        item.qty = double.tryParse(qty.text) ?? item.qty;
        item.price = double.tryParse(price.text) ?? item.price;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inv = widget.invoice;
    String d(DateTime t) =>
        '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}/${t.year}';
    const bold = TextStyle(fontWeight: FontWeight.w700);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Paper(
          boundaryKey: _paper,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'TAX INVOICE',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 6),
              Text('No: ${inv.number}    Date: ${d(inv.date)}'),
              Text(
                'Bill to: ${inv.buyer.isEmpty ? '—' : inv.buyer}',
                key: const ValueKey('thiran.invoice.buyer'),
              ),
              const SizedBox(height: 10),
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(4),
                  1: FlexColumnWidth(1.4),
                  2: FlexColumnWidth(2),
                  3: FlexColumnWidth(2.4),
                },
                border: const TableBorder(
                  horizontalInside: BorderSide(color: Colors.black12),
                ),
                children: [
                  const TableRow(
                    children: [
                      Text('Item', style: bold),
                      Text('Qty', style: bold, textAlign: TextAlign.right),
                      Text('Rate', style: bold, textAlign: TextAlign.right),
                      Text('Amount', style: bold, textAlign: TextAlign.right),
                    ],
                  ),
                  for (final i in inv.items)
                    TableRow(
                      children: [
                        GestureDetector(
                          onTap: () => _editItem(i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(i.name),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(_num(i.qty), textAlign: TextAlign.right),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            formatInr(i.price),
                            textAlign: TextAlign.right,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            formatInr(i.amount),
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const Divider(color: Colors.black26),
              _sumRow('Subtotal', inv.subtotal),
              if (inv.gstPercent > 0) ...[
                _sumRow('CGST ${_num(inv.gstPercent / 2)}%', inv.cgst),
                _sumRow('SGST ${_num(inv.gstPercent / 2)}%', inv.sgst),
              ],
              _sumRow(
                'Total ₹',
                inv.total,
                strong: true,
                key: const ValueKey('thiran.invoice.total'),
              ),
              const SizedBox(height: 6),
              Text(
                inv.totalInWords,
                style: const TextStyle(fontStyle: FontStyle.italic),
              ),
              const SizedBox(height: 8),
              const Text(
                'Made offline with Thinai',
                style: TextStyle(fontSize: 9, color: Colors.black45),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          tr(context, 'Tap an item to fix it.', 'திருத்த பொருளைத் தொடுங்கள்.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('thiran.invoice.share'),
          onPressed: () {
            final b = _boundary(_paper);
            if (b != null) widget.actions.sharePdf('${inv.number}.pdf', b);
          },
          icon: const Icon(Icons.picture_as_pdf_rounded),
          label: Text(tr(context, 'Share invoice PDF', 'பில் PDF பகிர்')),
        ),
      ],
    );
  }

  Widget _sumRow(String label, double v, {bool strong = false, Key? key}) {
    final style = strong
        ? const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)
        : null;
    return Row(
      key: key,
      children: [
        const Spacer(),
        Text(label, style: style),
        const SizedBox(width: 16),
        SizedBox(
          width: 110,
          child: Text(formatInr(v), textAlign: TextAlign.right, style: style),
        ),
      ],
    );
  }
}

String _num(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

// ------------------------------------------------------------------ spend

class SpendView extends StatefulWidget {
  const SpendView({super.key, required this.txns, required this.actions});

  final List<Txn> txns;
  final ThiranActions actions;

  @override
  State<SpendView> createState() => _SpendViewState();
}

class _SpendViewState extends State<SpendView> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = summarise(widget.txns);
    if (widget.txns.isEmpty) {
      return Text(
        tr(
          context,
          'No amounts found in these messages.',
          'இந்த மெசேஜ்களில் தொகை இல்லை.',
        ),
      );
    }
    final maxCat = s.byCategory.values.fold<double>(0, (a, b) => b > a ? b : a);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _stat(
                context,
                tr(context, 'Spent', 'செலவு'),
                s.spent,
                Colors.red.shade700,
                const ValueKey('thiran.spend.spent'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _stat(
                context,
                tr(context, 'Received', 'வரவு'),
                s.received,
                Colors.green.shade700,
                null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          tr(context, 'By category', 'வகை வாரியாக'),
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        for (final e in s.byCategory.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(width: 96, child: Text(e.key)),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: maxCat == 0 ? 0 : e.value / maxCat,
                      minHeight: 12,
                    ),
                  ),
                ),
                SizedBox(
                  width: 92,
                  child: Text(
                    '₹${formatInr(e.value)}',
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        Text(
          tr(context, 'Transactions', 'பரிவர்த்தனைகள்'),
          style: theme.textTheme.titleSmall,
        ),
        for (final t in widget.txns)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(t.merchant),
            subtitle: DropdownButton<String>(
              value: spendCategories.contains(t.category)
                  ? t.category
                  : 'Other',
              isDense: true,
              underline: const SizedBox.shrink(),
              items: [
                for (final c in spendCategories)
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (c) => setState(() => t.category = c ?? t.category),
            ),
            trailing: Text(
              '${t.credit ? '+' : '−'}₹${formatInr(t.amount)}',
              style: TextStyle(
                color: t.credit ? Colors.green.shade700 : null,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('thiran.spend.csv'),
          onPressed: () => widget.actions.shareText(
            'spends.csv',
            txnsCsv(widget.txns),
            'text/csv',
          ),
          icon: const Icon(Icons.table_view_rounded),
          label: Text(tr(context, 'Export CSV', 'CSV ஏற்றுமதி')),
        ),
      ],
    );
  }

  Widget _stat(
    BuildContext context,
    String label,
    double v,
    Color color,
    Key? key,
  ) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          Text(
            '₹${formatInr(v)}',
            key: key,
            style: theme.textTheme.titleLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------- reminders

class RemindersView extends StatefulWidget {
  const RemindersView({
    super.key,
    required this.reminders,
    required this.actions,
  });

  final List<Reminder> reminders;
  final ThiranActions actions;

  @override
  State<RemindersView> createState() => _RemindersViewState();
}

class _RemindersViewState extends State<RemindersView> {
  String _when(BuildContext context, DateTime? t) {
    if (t == null) return tr(context, 'Pick a time', 'நேரம் தேர்வு');
    final loc = MaterialLocalizations.of(context);
    return '${loc.formatMediumDate(t)}, ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(t))}';
  }

  Future<void> _pick(Reminder r) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: r.at ?? now,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 730)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(r.at ?? DateTime(0, 1, 1, 9)),
    );
    if (time == null) return;
    setState(() {
      r.at = DateTime(date.year, date.month, date.day, time.hour, time.minute);
      r.selected = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.reminders;
    if (list.isEmpty) {
      return Text(
        tr(
          context,
          'No tasks found in this chat.',
          'இந்த சாட்டில் பணிகள் இல்லை.',
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in list)
          Card(
            child: ListTile(
              leading: Checkbox(
                value: r.selected && r.at != null,
                onChanged: r.at == null
                    ? null
                    : (v) => setState(() => r.selected = v ?? false),
              ),
              title: Text(r.title),
              subtitle: InkWell(
                onTap: () => _pick(r),
                child: Text(
                  '${_when(context, r.at)}   ·   “${r.whenText}”',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              trailing: IconButton(
                tooltip: tr(context, 'Add to calendar', 'காலண்டரில் சேர்'),
                icon: const Icon(Icons.event_rounded),
                onPressed: r.at == null
                    ? null
                    : () async {
                        final ok = await widget.actions.addToCalendar(
                          r.title,
                          r.at!,
                        );
                        if (!ok && context.mounted) {
                          _toast(
                            context,
                            tr(
                              context,
                              'No calendar app found',
                              'காலண்டர் ஆப் இல்லை',
                            ),
                          );
                        }
                      },
              ),
            ),
          ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('thiran.reminders.ics'),
          onPressed: () => widget.actions.shareText(
            'reminders.ics',
            remindersIcs(list),
            'text/calendar',
          ),
          icon: const Icon(Icons.ios_share_rounded),
          label: Text(
            tr(
              context,
              'Share all as calendar file',
              'அனைத்தையும் காலண்டர் கோப்பாகப் பகிர்',
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- contact

class ContactView extends StatefulWidget {
  const ContactView({super.key, required this.contact, required this.actions});

  final Contact contact;
  final ThiranActions actions;

  @override
  State<ContactView> createState() => _ContactViewState();
}

class _ContactViewState extends State<ContactView> {
  Widget _field(
    String label,
    String value,
    void Function(String) set,
    String key,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextFormField(
      key: ValueKey('thiran.contact.$key'),
      initialValue: value,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      onChanged: set,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = widget.contact;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(tr(context, 'Name', 'பெயர்'), c.name, (v) => c.name = v, 'name'),
        _field(
          tr(context, 'Company', 'நிறுவனம்'),
          c.company,
          (v) => c.company = v,
          'company',
        ),
        _field(
          tr(context, 'Job title', 'பதவி'),
          c.title,
          (v) => c.title = v,
          'title',
        ),
        _field(tr(context, 'City', 'ஊர்'), c.city, (v) => c.city = v, 'city'),
        _field(
          tr(context, 'Phones', 'தொலைபேசி'),
          c.phones.join(', '),
          (v) => c.phones = [
            for (final p in v.split(','))
              if (p.trim().isNotEmpty) p.trim(),
          ],
          'phones',
        ),
        _field(
          tr(context, 'Email', 'மின்னஞ்சல்'),
          c.emails.join(', '),
          (v) => c.emails = [
            for (final p in v.split(','))
              if (p.trim().isNotEmpty) p.trim(),
          ],
          'emails',
        ),
        if (c.website.isNotEmpty)
          _field('Website', c.website, (v) => c.website = v, 'website'),
        const SizedBox(height: 4),
        FilledButton.icon(
          key: const ValueKey('thiran.contact.save'),
          onPressed: () async {
            final ok = await widget.actions.saveContact(c);
            if (!ok && context.mounted) {
              _toast(
                context,
                tr(context, 'No contacts app found', 'தொடர்புகள் ஆப் இல்லை'),
              );
            }
          },
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: Text(tr(context, 'Save to contacts', 'தொடர்புகளில் சேமி')),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => widget.actions.shareText(
            '${c.name.isEmpty ? 'contact' : c.name.replaceAll(RegExp(r'[^\w]+'), '_')}.vcf',
            contactVcf(c),
            'text/x-vcard',
          ),
          icon: const Icon(Icons.share_rounded),
          label: Text(tr(context, 'Share vCard', 'vCard பகிர்')),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------- letter

class LetterView extends StatefulWidget {
  const LetterView({super.key, required this.letter, required this.actions});

  final Letter letter;
  final ThiranActions actions;

  @override
  State<LetterView> createState() => _LetterViewState();
}

class _LetterViewState extends State<LetterView> {
  final _paper = GlobalKey();

  static const _kindNames = {
    'leave': 'விடுப்பு (Leave)',
    'permission': 'அனுமதி (Permission)',
    'complaint': 'புகார் (Complaint)',
    'request': 'கோரிக்கை (Request)',
    'thanks': 'நன்றி (Thanks)',
  };

  @override
  Widget build(BuildContext context) {
    final l = widget.letter;
    final doc = letterDocument(l);
    InputDecoration deco(String label) => InputDecoration(
      labelText: label,
      isDense: true,
      border: const OutlineInputBorder(),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          initialValue: letterKinds.contains(l.kind) ? l.kind : 'request',
          decoration: deco(tr(context, 'Letter type', 'கடித வகை')),
          items: [
            for (final k in letterKinds)
              DropdownMenuItem(value: k, child: Text(_kindNames[k]!)),
          ],
          onChanged: (v) => setState(() => l.kind = v ?? l.kind),
        ),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: l.to,
          decoration: deco(tr(context, 'To', 'பெறுநர்')),
          onChanged: (v) => setState(() => l.to = v),
        ),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: l.from,
          decoration: deco(tr(context, 'From', 'அனுப்புநர்')),
          onChanged: (v) => setState(() => l.from = v),
        ),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: l.reason,
          decoration: deco(tr(context, 'Reason', 'காரணம்')),
          onChanged: (v) => setState(() => l.reason = v),
        ),
        if (l.kind == 'leave') ...[
          const SizedBox(height: 8),
          TextFormField(
            initialValue: l.days > 0 ? '${l.days}' : '',
            keyboardType: TextInputType.number,
            decoration: deco(tr(context, 'Days', 'நாட்கள்')),
            onChanged: (v) => setState(() => l.days = int.tryParse(v) ?? 0),
          ),
        ],
        const SizedBox(height: 12),
        _Paper(
          boundaryKey: _paper,
          child: Text(
            doc,
            key: const ValueKey('thiran.letter.text'),
            style: const TextStyle(fontSize: 13, height: 1.6),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('thiran.letter.share'),
          onPressed: () {
            final b = _boundary(_paper);
            if (b != null) widget.actions.sharePdf('letter.pdf', b);
          },
          icon: const Icon(Icons.picture_as_pdf_rounded),
          label: Text(tr(context, 'Share letter PDF', 'கடிதம் PDF பகிர்')),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: doc));
            _toast(context, tr(context, 'Copied', 'நகலெடுக்கப்பட்டது'));
          },
          icon: const Icon(Icons.copy_rounded),
          label: Text(tr(context, 'Copy text', 'உரையை நகலெடு')),
        ),
      ],
    );
  }
}
