/// The skill store: the Thiran skills that ship inside the app.
///
/// Offline and fixed for now. Each entry pairs a skill with what the store
/// shows for it, in English and Tamil.
library;

import 'package:flutter/material.dart';

import 'skills/contact_skill.dart';
import 'skills/invoice_skill.dart';
import 'skills/letter_skill.dart';
import 'skills/reminder_skill.dart';
import 'skills/spend_skill.dart';
import 'thiran_format.dart';

class ThiranEntry {
  final ThiranSkill skill;
  final IconData icon;
  final Color color;
  final String title;
  final String titleTa;
  final String tagline;
  final String taglineTa;

  /// What to paste, shown as the input's hint.
  final String inputHint;
  final String inputHintTa;

  /// A ready input for "Try an example".
  final String example;

  const ThiranEntry({
    required this.skill,
    required this.icon,
    required this.color,
    required this.title,
    required this.titleTa,
    required this.tagline,
    required this.taglineTa,
    required this.inputHint,
    required this.inputHintTa,
    required this.example,
  });

  String get id => skill.id;
}

const thiranCatalog = <ThiranEntry>[
  ThiranEntry(
    skill: invoiceSkill,
    icon: Icons.receipt_long_rounded,
    color: Color(0xFF2E7D32),
    title: 'Invoice maker',
    titleTa: 'பில் தயாரிப்பு',
    tagline: 'Type the order, get a GST invoice PDF',
    taglineTa: 'ஆர்டரை எழுதுங்கள், GST பில் PDF ஆக வரும்',
    inputHint:
        'e.g. 50 jute bags ₹40, 20 cotton bags ₹65 for Ravi Traders, GST 5%',
    inputHintTa:
        'எ.கா. 50 jute bags ₹40, 20 cotton bags ₹65, Ravi Traders, GST 5%',
    example:
        'Bill to Ravi Traders: 50 jute bags at ₹40, 20 cotton bags ₹65 each, '
        '5 gift pouches 120, GST 5%',
  ),
  ThiranEntry(
    skill: spendSkill,
    icon: Icons.pie_chart_rounded,
    color: Color(0xFF6A1B9A),
    title: 'Spend tracker',
    titleTa: 'செலவு கணக்கு',
    tagline: 'Paste bank SMS, see where your money went',
    taglineTa: 'வங்கி SMS-ஐ ஒட்டுங்கள், பணம் எங்கே போனது என்று பாருங்கள்',
    inputHint: 'Paste your bank SMS messages, one per line',
    inputHintTa: 'வங்கி SMS-களை ஒட்டுங்கள், ஒரு வரிக்கு ஒன்று',
    example:
        'Rs.349.00 debited from A/c XX1234 to ZOMATO on 01-12-26. UPI Ref 8812\n'
        'INR 1,250.00 spent on HDFC Card XX9921 at RELIANCE SMART on 02-Dec-26\n'
        'Rs 2000 debited from A/c XX1234 to HP PETROL PUMP on 03-12-26\n'
        'Rs.799 paid to AIRTEL PREPAID via UPI on 04-12-26\n'
        'Rs 45,000.00 credited to A/c XX1234 by NEFT from ACME SOFTWARE SALARY\n'
        'Rs.450 debited to REDBUS INDIA on 06-12-26 UPI Ref 1201\n'
        'INR 649.00 spent at APOLLO PHARMACY on 07-12-26\n'
        'Rs 3000 sent to MURUGAN K via UPI on 08-12-26',
  ),
  ThiranEntry(
    skill: reminderSkill,
    icon: Icons.event_available_rounded,
    color: Color(0xFF1565C0),
    title: 'Chat to reminders',
    titleTa: 'சாட்டிலிருந்து நினைவூட்டல்',
    tagline: 'Paste a WhatsApp chat, get calendar reminders',
    taglineTa: 'WhatsApp சாட்டை ஒட்டுங்கள், காலண்டர் நினைவூட்டல்கள் வரும்',
    inputHint: 'Paste the chat here',
    inputHintTa: 'சாட்டை இங்கே ஒட்டுங்கள்',
    example:
        'Ravi: Bro send me the bag quotation by tomorrow 5pm\n'
        'Me: sure\n'
        'Ravi: and we have the supplier meeting on Monday 11am\n'
        'Anu: Dont forget to pay the EB bill before 15th\n'
        'Ravi: also call Suresh about the printing on Friday evening',
  ),
  ThiranEntry(
    skill: contactSkill,
    icon: Icons.contact_phone_rounded,
    color: Color(0xFFEF6C00),
    title: 'Contact saver',
    titleTa: 'தொடர்பு சேமிப்பு',
    tagline: 'Paste a signature or card, save the contact',
    taglineTa: 'கையொப்பம் அல்லது கார்டை ஒட்டுங்கள், தொடர்பாகச் சேமியுங்கள்',
    inputHint: 'Paste an email signature, card text or message',
    inputHintTa: 'மின்னஞ்சல் கையொப்பம், கார்டு அல்லது மெசேஜை ஒட்டுங்கள்',
    example:
        'Thanks & Regards,\n'
        'R. Meena\n'
        'Purchase Head, Kongu Eco Bags Pvt Ltd\n'
        'Perundurai Road, Erode\n'
        'Mob: +91 94430 56789 | meena@kongubags.in\n'
        'www.kongubags.in',
  ),
  ThiranEntry(
    skill: letterSkill,
    icon: Icons.history_edu_rounded,
    color: Color(0xFFC62828),
    title: 'Tamil letter',
    titleTa: 'தமிழ்க் கடிதம்',
    tagline: 'Say it in one line, get a formal Tamil letter',
    taglineTa: 'ஒரு வரியில் சொல்லுங்கள், முறையான தமிழ்க் கடிதம் வரும்',
    inputHint: 'e.g. leave letter for 2 days, fever, to HM, from Kavin 7th A',
    inputHintTa: 'எ.கா. leave letter 2 days, fever, to HM, from Kavin 7th A',
    example:
        'Leave letter for 2 days from Monday for fever, to the HM, from Kavin, 7th A',
  ),
];

ThiranEntry? thiranEntry(String id) {
  for (final e in thiranCatalog) {
    if (e.id == id) return e;
  }
  return null;
}
