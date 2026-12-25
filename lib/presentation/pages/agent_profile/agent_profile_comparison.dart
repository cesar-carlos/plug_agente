import 'package:flutter/foundation.dart';
import 'package:plug_agente/application/dtos/fetched_agent_hub_profile.dart';
import 'package:plug_agente/application/validation/agent_profile_schema.dart';
import 'package:plug_agente/application/validation/agent_profile_validation_messages.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:result_dart/result_dart.dart';

enum ProfileSource { draft, hub }

enum ProfileField {
  name,
  tradeName,
  document,
  phone,
  mobile,
  email,
  street,
  number,
  district,
  postalCode,
  city,
  state,
  notes;

  String label(AppLocalizations l) => switch (this) {
    ProfileField.name => l.agentProfileFieldName,
    ProfileField.tradeName => l.agentProfileFieldTradeName,
    ProfileField.document => l.agentProfileFieldDocument,
    ProfileField.phone => l.agentProfileFieldPhone,
    ProfileField.mobile => l.agentProfileFieldMobile,
    ProfileField.email => l.agentProfileFieldEmail,
    ProfileField.street => l.agentProfileFieldStreet,
    ProfileField.number => l.agentProfileFieldNumber,
    ProfileField.district => l.agentProfileFieldDistrict,
    ProfileField.postalCode => l.agentProfileFieldPostalCode,
    ProfileField.city => l.agentProfileFieldCity,
    ProfileField.state => l.agentProfileFieldState,
    ProfileField.notes => l.agentProfileFieldNotes,
  };

  String normalize(String value) => switch (this) {
    document || mobile || phone || postalCode => value.replaceAll(RegExp(r'\D'), ''),
    email => value.trim().toLowerCase(),
    state => value.trim().toUpperCase(),
    _ => value.trim(),
  };
}

typedef ProfileValues = Map<ProfileField, String>;

ProfileValues profileValues(AgentProfile p) => {
  ProfileField.name: p.name,
  ProfileField.tradeName: p.tradeName,
  ProfileField.document: p.document,
  ProfileField.phone: p.phone ?? '',
  ProfileField.mobile: p.mobile,
  ProfileField.email: p.email,
  ProfileField.street: p.address.street,
  ProfileField.number: p.address.number,
  ProfileField.district: p.address.district,
  ProfileField.postalCode: p.address.postalCode,
  ProfileField.city: p.address.city,
  ProfileField.state: p.address.state,
  ProfileField.notes: p.notes ?? '',
};

Result<AgentProfile> validateProfileValues(ProfileValues values, AgentProfileValidationMessages messages) =>
    AgentProfile.fromFormFields(
      name: values[ProfileField.name]!,
      tradeName: values[ProfileField.tradeName]!,
      document: values[ProfileField.document]!,
      phone: values[ProfileField.phone]!,
      mobile: values[ProfileField.mobile]!,
      email: values[ProfileField.email]!,
      street: values[ProfileField.street]!,
      number: values[ProfileField.number]!,
      district: values[ProfileField.district]!,
      postalCode: values[ProfileField.postalCode]!,
      city: values[ProfileField.city]!,
      state: values[ProfileField.state]!,
      notes: values[ProfileField.notes]!,
      validationMessages: messages,
    );

class AgentProfileComparison {
  AgentProfileComparison(this.expected, ProfileValues draft, this.catalog)
    : local = Map.unmodifiable(draft),
      hub = Map.unmodifiable(profileValues(catalog.profile));

  final Config expected;
  final FetchedAgentHubProfile catalog;
  final ProfileValues local;
  final ProfileValues hub;
  late final List<ProfileField> differences = List.unmodifiable(
    ProfileField.values.where((field) => field.normalize(local[field]!) != field.normalize(hub[field]!)),
  );

  bool matchesDraft(ProfileValues current) => mapEquals(local, current);

  ProfileValues selected(Map<ProfileField, ProfileSource> choices) => {
    for (final field in ProfileField.values) field: choices[field] == ProfileSource.draft ? local[field]! : hub[field]!,
  };
}
