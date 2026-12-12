/// The skill check's cases: ten per skill, written like real input.
///
/// Dates are relative to [kEvalNow] (Saturday 12 Dec 2026, 10:00).
library;

import 'thiran_eval.dart';

const thiranEvalCases = <String, List<ThiranCase>>{
  'invoice': [
    ThiranCase(
      'Bill to Ravi Traders: 50 jute bags at ₹40, 20 cotton bags ₹65 each, GST 5%',
      {
        'buyer': 'Ravi Traders',
        'item:jute': '2000',
        'item:cotton': '1300',
        'total': '3465',
      },
    ),
    ThiranCase('Kumar Stores - 10 kg sugar 45, 5 kg dal 120, no gst', {
      'buyer': 'Kumar Stores',
      'item:sugar': '450',
      'item:dal': '600',
      'total': '1050',
    }),
    ThiranCase(
      'invoice for Selvam Hardware 4 paint buckets 850 each and 2 brushes 60 gst 18%',
      {
        'buyer': 'Selvam Hardware',
        'item:paint': '3400',
        'item:brush': '120',
        'total': '4153.6',
      },
    ),
    ThiranCase('3 shirts 499, 2 pants 899 to Arun, GST 12%', {
      'buyer': 'Arun',
      'item:shirt': '1497',
      'item:pant': '1798',
      'total': '3690.4',
    }),
    ThiranCase(
      'For Meena Florist: 100 rose bunches @ 25, 40 jasmine strings @ 30',
      {
        'buyer': 'Meena Florist',
        'item:rose': '2500',
        'item:jasmine': '1200',
        'total': '3700',
      },
    ),
    ThiranCase(
      'Sri Ganesh Bakery order 6 cakes 550 each, 24 puffs 20 each, 5% GST',
      {
        'buyer': 'Sri Ganesh Bakery',
        'item:cake': '3300',
        'item:puff': '480',
        'total': '3969',
      },
    ),
    ThiranCase('Billing Priya Tex: 200 meters cotton cloth at 85, GST 5%', {
      'buyer': 'Priya Tex',
      'item:cotton': '17000',
      'total': '17850',
    }),
    ThiranCase(
      '2 laptop bags 1200, 5 pen drives 350, 1 mouse 450 for Kavin Computers gst 18%',
      {
        'buyer': 'Kavin Computers',
        'item:laptop': '2400',
        'item:pen': '1750',
        'item:mouse': '450',
        'total': '5428',
      },
    ),
    ThiranCase('Raja Mess: 30 meals at 90 and 30 sweets at 15', {
      'buyer': 'Raja Mess',
      'item:meal': '2700',
      'item:sweet': '450',
      'total': '3150',
    }),
    ThiranCase('quote to Anbu Agencies 12 steel boxes 640, GST 12%', {
      'buyer': 'Anbu Agencies',
      'item:steel': '7680',
      'total': '8601.6',
    }),
  ],
  'spend': [
    ThiranCase(
      'Rs.349.00 debited from A/c XX1234 to ZOMATO on 01-12-26\n'
      'Rs 2000 debited from A/c XX1234 to HP PETROL PUMP on 03-12-26\n'
      'Rs.799 paid to AIRTEL PREPAID via UPI',
      {
        'spent': '3148',
        'cat:zomato': 'Food',
        'cat:hp petrol pump': 'Fuel',
        'cat:airtel prepaid': 'Bills',
      },
    ),
    ThiranCase(
      'INR 1,250.00 spent on HDFC Card at RELIANCE SMART on 02-Dec\n'
      'Rs 45,000.00 credited to A/c XX1234 by NEFT ACME SALARY\n'
      'INR 649.00 spent at APOLLO PHARMACY on 07-12-26',
      {
        'spent': '1899',
        'cat:reliance smart': 'Groceries',
        'cat:apollo pharmacy': 'Health',
      },
    ),
    ThiranCase(
      'Rs.450 debited to REDBUS INDIA on 06-12-26\n'
      'Rs 3000 sent to MURUGAN K via UPI on 08-12-26\n'
      'Rs.199 debited to NETFLIX on 09-12-26',
      {
        'spent': '3649',
        'cat:redbus india': 'Travel',
        'cat:murugan k': 'Transfer',
        'cat:netflix': 'Entertainment',
      },
    ),
    ThiranCase(
      'Rs 12,000 debited to SRI LAKSHMI RENTALS rent Dec\n'
      'Rs.560 debited to SWIGGY INSTAMART\n'
      'Rs 1,450 paid to TNEB electricity bill',
      {
        'spent': '14010',
        'cat:sri lakshmi rentals': 'Rent',
        'cat:tneb': 'Bills',
      },
    ),
    ThiranCase(
      'INR 2,999.00 spent at AMAZON on HDFC card\n'
      'Rs.120 debited to UBER INDIA\n'
      'Rs 15,000 debited to PSG COLLEGE FEES',
      {
        'spent': '18119',
        'cat:amazon': 'Shopping',
        'cat:uber india': 'Travel',
        'cat:psg college fees': 'Education',
      },
    ),
    ThiranCase(
      'Rs.89 debited to DOMINOS PIZZA\n'
      'Rs 3,200 debited at INDIAN OIL FUEL STATION\n'
      'Rs.650 paid to BIGBASKET',
      {
        'spent': '3939',
        'cat:dominos pizza': 'Food',
        'cat:indian oil': 'Fuel',
        'cat:bigbasket': 'Groceries',
      },
    ),
    ThiranCase(
      'Rs 500 sent to ANITHA R via GPay\n'
      'Rs.1,099 debited to MYNTRA\n'
      'Rs 299 debited to JIO RECHARGE',
      {
        'spent': '1898',
        'cat:anitha r': 'Transfer',
        'cat:myntra': 'Shopping',
        'cat:jio recharge': 'Bills',
      },
    ),
    ThiranCase(
      'Rs.780 debited to MEDPLUS PHARMACY\n'
      'Rs 2,150 debited to IRCTC ticket booking\n'
      'Rs.320 debited to SARAVANA BHAVAN',
      {
        'spent': '3250',
        'cat:medplus pharmacy': 'Health',
        'cat:irctc': 'Travel',
        'cat:saravana bhavan': 'Food',
      },
    ),
    ThiranCase(
      'Rs 399 debited to BOOKMYSHOW movie tickets\n'
      'Rs.1,800 debited to DMART\n'
      'Rs 25,000 credited SALARY from KONGU MILLS',
      {
        'spent': '2199',
        'cat:bookmyshow': 'Entertainment',
        'cat:dmart': 'Groceries',
      },
    ),
    ThiranCase(
      'Rs.2,500 debited to CHENNAI SILKS\n'
      'Rs 60 debited to RAPIDO BIKE\n'
      'Rs.999 debited to ACT FIBERNET broadband',
      {
        'spent': '3559',
        'cat:chennai silks': 'Shopping',
        'cat:rapido bike': 'Travel',
        'cat:act fibernet': 'Bills',
      },
    ),
  ],
  'reminders': [
    ThiranCase(
      'Ravi: send me the bag quotation by tomorrow 5pm\nMe: sure\n'
      'Ravi: supplier meeting on Monday 11am',
      {
        'task:quotation': '2026-12-13T17:00',
        'task:meeting': '2026-12-14T11:00',
      },
    ),
    ThiranCase(
      'Anu: pay the EB bill before 15th\nAmma: doctor appointment 18 Dec 10:30 am',
      {'task:eb bill': '2026-12-15T09:00', 'task:doctor': '2026-12-18T10:30'},
    ),
    ThiranCase(
      'Boss: submit the report on Friday evening\nBoss: and call the client tomorrow 3pm',
      {'task:report': '2026-12-18T18:00', 'task:call': '2026-12-13T15:00'},
    ),
    ThiranCase(
      'Karthik: cricket match on Sunday 7am at the ground\nKarthik: bring the bat',
      {'task:cricket': '2026-12-13T07:00'},
    ),
    ThiranCase(
      'Priya: school fees last date 20/12\nPriya: PTA meeting Wednesday 4pm',
      {'task:fees': '2026-12-20T09:00', 'task:pta': '2026-12-16T16:00'},
    ),
    ThiranCase(
      'Suresh: deliver 200 bags to Tiruppur on 22 Dec\nMe: ok\n'
      'Suresh: collect payment day after tomorrow',
      {'task:deliver': '2026-12-22T09:00', 'task:payment': '2026-12-14T09:00'},
    ),
    ThiranCase(
      'Wife: buy vegetables tonight\nWife: gas booking tomorrow morning',
      {'task:vegetables': '2026-12-12T20:00', 'task:gas': '2026-12-13T09:00'},
    ),
    ThiranCase(
      'HR: interview with Meena on Tuesday 2:30 pm\nHR: send offer letter by 19th',
      {'task:interview': '2026-12-15T14:30', 'task:offer': '2026-12-19T09:00'},
    ),
    ThiranCase(
      'Dad: renew the bike insurance on 28 Dec\nDad: temple visit next week',
      {'task:insurance': '2026-12-28T09:00', 'task:temple': '2026-12-19T09:00'},
    ),
    ThiranCase(
      'Team: release the app on Thursday 6pm\nTeam: demo to client Monday 10am',
      {'task:release': '2026-12-17T18:00', 'task:demo': '2026-12-14T10:00'},
    ),
  ],
  'contact': [
    ThiranCase(
      'Thanks & Regards,\nR. Meena\nPurchase Head, Kongu Eco Bags Pvt Ltd\nErode\n'
      'Mob: +91 94430 56789 | meena@kongubags.in',
      {
        'name': 'R. Meena',
        'company': 'Kongu Eco Bags',
        'title': 'Purchase Head',
        'phone': '+919443056789',
        'email': 'meena@kongubags.in',
      },
    ),
    ThiranCase(
      'Hi this is Priya from Bloom Florist, Erode. call me 9876543210',
      {'name': 'Priya', 'company': 'Bloom Florist', 'phone': '+919876543210'},
    ),
    ThiranCase(
      'Arun Kumar | Senior Developer | Zoho Corp | arun.k@zoho.com | 98400 11223',
      {
        'name': 'Arun Kumar',
        'company': 'Zoho',
        'title': 'Senior Developer',
        'phone': '+919840011223',
        'email': 'arun.k@zoho.com',
      },
    ),
    ThiranCase(
      'Dr. S. Lakshmi, Dentist\nSmile Care Clinic, Salem\nPh: 0427 2445566, 93450 77889',
      {
        'name': 'Lakshmi',
        'company': 'Smile Care Clinic',
        'title': 'Dentist',
        'phone': '+919345077889',
      },
    ),
    ThiranCase(
      'Regards\nVignesh\nSales Executive\nSri Murugan Tex, Tiruppur\n+91-99944-55667',
      {
        'name': 'Vignesh',
        'company': 'Sri Murugan Tex',
        'title': 'Sales Executive',
        'phone': '+919994455667',
      },
    ),
    ThiranCase(
      'Kavitha Raman - HR Manager at Lakshmi Mills, Coimbatore. kavitha@lakshmimills.com',
      {
        'name': 'Kavitha Raman',
        'company': 'Lakshmi Mills',
        'title': 'HR Manager',
        'email': 'kavitha@lakshmimills.com',
      },
    ),
    ThiranCase(
      'Electrician Murugan, Gandhi Nagar. Contact 8870012345 any time',
      {'name': 'Murugan', 'title': 'Electrician', 'phone': '+918870012345'},
    ),
    ThiranCase(
      'Best,\nJohn Mathew\nFounder & CEO, Nilgiri Tea Co.\njohn@nilgiritea.in\n+91 90030 12121',
      {
        'name': 'John Mathew',
        'company': 'Nilgiri Tea',
        'title': 'Founder',
        'phone': '+919003012121',
        'email': 'john@nilgiritea.in',
      },
    ),
    ThiranCase(
      'Sundar, Branch Manager, Indian Bank Perundurai branch, 04294 220011, 94861 23456',
      {
        'name': 'Sundar',
        'company': 'Indian Bank',
        'title': 'Branch Manager',
        'phone': '+919486123456',
      },
    ),
    ThiranCase(
      'Nithya S\nGraphic Designer\nPixel Studio, Madurai\nnithya.design@gmail.com',
      {
        'name': 'Nithya',
        'company': 'Pixel Studio',
        'title': 'Graphic Designer',
        'email': 'nithya.design@gmail.com',
      },
    ),
  ],
  'letter': [
    ThiranCase(
      'Leave letter for 2 days from Monday for fever, to the HM, from Kavin, 7th A',
      {
        'letter:kind': 'விடுப்பு',
        'letter:to': 'தலைமை ஆசிரியர்',
        'letter:reason': 'காய்ச்சல்',
        'letter:days': '2 நாட்கள்',
        'letter:from': 'Kavin',
      },
    ),
    ThiranCase(
      'complaint to EB office, street light not working in Gandhi Nagar, from Selvi',
      {
        'letter:kind': 'புகார்',
        'letter:to': 'மின்வாரிய',
        'letter:reason': 'தெருவிளக்கு',
        'letter:from': 'Selvi',
      },
    ),
    ThiranCase(
      'leave letter to class teacher for 1 day tomorrow, cousin wedding, from Anu 9th B',
      {
        'letter:kind': 'விடுப்பு',
        'letter:to': 'வகுப்பு ஆசிரியர்',
        'letter:reason': 'திருமண',
        'letter:from': 'Anu',
      },
    ),
    ThiranCase(
      'request letter to principal for bonafide certificate from Ramesh, BSc 2nd year',
      {
        'letter:kind': 'வேண்டுதல்',
        'letter:to': 'முதல்வர்',
        'letter:reason': 'உண்மைச் சான்றிதழ்',
        'letter:from': 'Ramesh',
      },
    ),
    ThiranCase(
      'write a complaint to the municipality about garbage not cleared, from Lakshmi, Ward 12',
      {
        'letter:kind': 'புகார்',
        'letter:to': 'நகராட்சி',
        'letter:reason': 'குப்பை',
        'letter:from': 'Lakshmi',
      },
    ),
    ThiranCase(
      'leave for 3 days from Wednesday to my manager, native place travel, from Suresh',
      {
        'letter:kind': 'விடுப்பு',
        'letter:to': 'மேலாளர்',
        'letter:reason': 'சொந்த ஊர்',
        'letter:days': '3 நாட்கள்',
        'letter:from': 'Suresh',
      },
    ),
    ThiranCase(
      'thanks letter to the collector for new road, from Karthik, Kodumudi',
      {
        'letter:kind': 'நன்றி தெரிவி',
        'letter:to': 'மாவட்ட ஆட்சியர்',
        'letter:from': 'Karthik',
      },
    ),
    ThiranCase(
      'complaint to the police inspector about noise at night, from Mohan',
      {
        'letter:kind': 'புகார்',
        'letter:to': 'காவல் ஆய்வாளர்',
        'letter:reason': 'ஒலி',
        'letter:from': 'Mohan',
      },
    ),
    ThiranCase(
      'request to the bank manager for a new ration card address proof letter, from Geetha',
      {
        'letter:kind': 'வேண்டுதல்',
        'letter:to': 'கிளை மேலாளர்',
        'letter:from': 'Geetha',
      },
    ),
    ThiranCase(
      'leave letter to HM for 2 days, stomach pain, from Divya 6th C',
      {
        'letter:kind': 'விடுப்பு',
        'letter:to': 'தலைமை ஆசிரியர்',
        'letter:reason': 'வயிற்று வலி',
        'letter:days': '2 நாட்கள்',
        'letter:from': 'Divya',
      },
    ),
  ],
};
