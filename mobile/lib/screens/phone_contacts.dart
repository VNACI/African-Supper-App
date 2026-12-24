import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';

import '../api.dart';
import '../ui.dart';

String? exactPhone(String raw, IsoCode country) {
  final dial = raw.trim();
  if (!RegExp(r'^[+0-9 ()\-.]+$').hasMatch(dial)) return null;
  try {
    final standard = dial.startsWith('00') ? '+${dial.substring(2)}' : dial;
    final phone = PhoneNumber.parse(standard, callerCountry: country);
    final result = '+${phone.countryCode}${phone.nsn}';
    return RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(result) ? result : null;
  } catch (_) {
    return null;
  }
}

bool get supportsPhoneContacts =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

Future<List<Json>?> findPhoneContacts(
    BuildContext context, SankofaApi api) async {
  final countryCode = api.countries.firstWhere(
        (item) => item['id'] == api.me['country'],
        orElse: () => {},
      )['iso_code'] ??
      Localizations.localeOf(context).countryCode;
  var country = IsoCode.values
      .firstWhere((c) => c.name == countryCode, orElse: () => IsoCode.SL);
  final chosen = await showDialog<IsoCode>(
    context: context,
    builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
              title: const Text('Find saved contacts'),
              content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                        '${EchoBrand.name} will check saved phone numbers once. Only numbers are sent for matching. Your address book isn’t stored.'),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<IsoCode>(
                      value: country,
                      isExpanded: true,
                      decoration: const InputDecoration(
                          labelText: 'Country code for local numbers'),
                      items: IsoCode.values
                          .map((c) =>
                              DropdownMenuItem(value: c, child: Text(c.name)))
                          .toList(),
                      onChanged: (value) {
                        if (value != null) update(() => country = value);
                      },
                    ),
                  ]),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, country),
                    child: const Text('Find contacts')),
              ],
            )),
  );
  if (chosen == null || !context.mounted) return null;
  if (!await FlutterContacts.requestPermission(readonly: true)) {
    throw ApiException(
        'Contacts permission was declined. You can still search for a username or number.');
  }
  final contacts = await FlutterContacts.getContacts(withProperties: true);
  final numbers = <String>{
    for (final contact in contacts)
      for (final phone in contact.phones)
        if (exactPhone(phone.number, chosen) case final String number) number,
  }.toList();
  if (!context.mounted) return null;
  final people = <String, Json>{};
  const batchSize = 150;
  for (var offset = 0; offset < numbers.length; offset += batchSize) {
    final result = await api.request('profiles/phone-matches/',
        method: 'POST',
        data: {'phone_numbers': numbers.skip(offset).take(batchSize).toList()});
    if (!context.mounted) return null;
    for (final person in rows(result)) {
      if (person['user_id'] is String)
        people[person['user_id'] as String] = person;
    }
  }
  return people.values.toList()
    ..sort((a, b) =>
        personName(a).toLowerCase().compareTo(personName(b).toLowerCase()));
}
