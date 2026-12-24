import 'package:flutter/material.dart';

const minimumPasswordLength = 10;
const maximumPasswordLength = 128;

List<({String label, bool met})> passwordRequirements(String input) {
  final value = input.trim();
  final length = value.runes.length;
  return [
    (
      label:
          'At least $minimumPasswordLength characters ($length/$minimumPasswordLength)',
      met: length >= minimumPasswordLength
    ),
    (
      label: 'One uppercase letter (A–Z)',
      met: RegExp(r'[A-Z]').hasMatch(value)
    ),
    (
      label: 'One lowercase letter (a–z)',
      met: RegExp(r'[a-z]').hasMatch(value)
    ),
    (label: 'One number (0–9)', met: RegExp(r'[0-9]').hasMatch(value)),
    (
      label: 'One symbol (such as !, @, # or ?)',
      met: value.codeUnits.any((unit) =>
          (unit >= 33 && unit <= 47) ||
          (unit >= 58 && unit <= 64) ||
          (unit >= 91 && unit <= 96) ||
          (unit >= 123 && unit <= 126))
    ),
    if (length > maximumPasswordLength)
      (label: 'No more than $maximumPasswordLength characters', met: false),
  ];
}

String? passwordRequirementsError(String value) {
  final missing = passwordRequirements(value).where((rule) => !rule.met);
  return missing.isEmpty
      ? null
      : 'Requirements still missing\n${missing.map((rule) => rule.label).join('\n')}';
}

class PasswordRequirements extends StatelessWidget {
  const PasswordRequirements({super.key, required this.controller});
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) {
          final colors = Theme.of(context).colorScheme;
          final passed = Theme.of(context).brightness == Brightness.dark
              ? const Color(0xff89dca4)
              : const Color(0xff206a3b);
          return Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Password requirements',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              for (final rule in passwordRequirements(value.text))
                Semantics(
                  label: '${rule.label}, ${rule.met ? 'met' : 'missing'}',
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Icon(
                          rule.met
                              ? Icons.check_circle_outline
                              : Icons.cancel_outlined,
                          size: 18,
                          color: rule.met ? passed : colors.error),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(rule.label,
                              style: TextStyle(
                                  color: rule.met ? passed : colors.error))),
                    ]),
                  ),
                ),
            ]),
          );
        },
      );
}
