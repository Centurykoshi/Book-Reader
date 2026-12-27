import 'dart:io';

import '../appearance.dart';
import 'owner_appearance_store.dart';
import 'owner_store.dart';

/// Typed controller adapter; core storage remains Flutter-independent and
/// uses only this authenticated owner's journal and derived local sidecar.
class OwnerAppearance {
  OwnerAppearance._(this._store);
  final OwnerAppearanceStore _store;
  static Future<OwnerAppearance> open(
    Directory root,
    String verifiedOwnerId,
    OwnerSyncStore journal,
  ) async => OwnerAppearance._(
    await OwnerAppearanceStore.open(
      root,
      verifiedOwnerId,
      journal,
      neutralDefaults: const ReaderAppearance().toJson(),
    ),
  );
  ReaderAppearance get value => ReaderAppearance.fromJson(_store.value);
  String get mode => _store.mode;
  Set<String> get localOnlyFields => _store.localOnlyFields;
  bool get selectionDeferred => _store.selectionDeferred;
  Future<void> setAppearance(ReaderAppearance value, {int? now}) =>
      _store.setAppearance(value.toJson(), now: now);
  Future<void> setPdfMode(String mode) => _store.setPdfMode(mode);
  Future<void> applyRemote() => _store.applyRemote();
}
