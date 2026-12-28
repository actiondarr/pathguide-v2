import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../route_memory/route_package.dart';
import '../settings/app_settings.dart';
import '../ui/saved_route_actions.dart';
import 'outdoor_gap_repair.dart';
import 'outdoor_gap_repair_page.dart';
import 'outdoor_replay_page.dart';
import 'outdoor_track.dart';
import 'outdoor_recording_page.dart';
import 'outdoor_recorder.dart';
import 'outdoor_route_overview.dart';
import 'outdoor_route_store.dart';

enum OutdoorRouteListMode { all, ready, drafts }

class OutdoorRouteList extends StatefulWidget {
  const OutdoorRouteList({
    super.key,
    required this.settings,
    this.showHeading = true,
    this.savedReview,
    this.openStore,
    this.replayBuilder,
    this.directionalReplayBuilder,
    this.startFavoritesImmediately = false,
    this.onSearchDestination,
    this.favoriteShortcutLimit,
    this.recentShortcutLimit = 0,
    this.onFinished,
    this.mode = OutdoorRouteListMode.all,
  });
  final AppSettings settings;
  final OutdoorRouteListMode mode;

  /// Open only this acknowledged saved version; never substitute a newer route.
  final ({
    String id,
    int version,
    String manifest,
    OutdoorReviewSection section,
  })?
  savedReview;
  final VoidCallback? onFinished, onSearchDestination;
  final bool showHeading;
  final Widget Function(RouteSnapshot, bool startImmediately)? replayBuilder;
  final Widget Function(
    RouteSnapshot,
    OutdoorReplayDirection,
    bool startImmediately,
  )?
  directionalReplayBuilder;
  final bool startFavoritesImmediately;

  /// Optional bounded, favourite/recent view embedded directly in the hub.
  /// Reuses the ordinary route row, preview, management and direction chooser.
  final int? favoriteShortcutLimit;
  final int recentShortcutLimit;
  final Future<OutdoorRouteStore> Function()? openStore;

  @override
  State<OutdoorRouteList> createState() => _OutdoorRouteListState();
}

class _OutdoorRouteListState extends State<OutdoorRouteList>
    with WidgetsBindingObserver {
  OutdoorRouteStore? _store;
  List<RouteLibraryEntry> _entries = const [];
  Set<String> _partialIds = const {};
  Set<String> _unreadableDrafts = const {};
  Set<String> _reverseShortcutIds = const {};

  bool _busy = true, _error = false;
  String? _actionError;
  bool get _shortcuts => widget.favoriteShortcutLimit != null;

  String tr(String zh, String en) =>
      widget.settings.language == AppLanguage.english ? en : zh;

  @override
  void initState() {
    super.initState();
    if (_shortcuts) WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    if (_shortcuts) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_shortcuts && !_busy && state == AppLifecycleState.resumed) _load();
  }

  bool _receiptOpened = false;

  Future<void> _load() async {
    final receipt = widget.savedReview;
    if (receipt != null) {
      if (_receiptOpened) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      _receiptOpened = true;
      try {
        _store ??= await (widget.openStore ?? OutdoorRouteStore.open)();
        final entry = await _freshEntry(receipt.id);
        if (_blocked(entry)) throw StateError("Saved route unavailable");
        if (!mounted) return;
        setState(() => _busy = false);
        await _preview(entry);
      } catch (_) {
        if (mounted) {
          setState(() {
            _busy = false;
            _actionError = tr(
              '未能核對啱啱儲存嘅版本。',
              'The saved version could not be verified.',
            );
          });
        }
      }
      if (mounted &&
          _actionError == null &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
      return;
    }
    if (_shortcuts &&
        widget.settings.outdoorRouteFavorites.isEmpty &&
        (widget.recentShortcutLimit == 0 ||
            widget.settings.outdoorRouteRecent.isEmpty)) {
      if (mounted) {
        setState(() {
          _entries = const [];
          _partialIds = const {};
          _unreadableDrafts = const {};
          _reverseShortcutIds = const {};
          _error = false;
          _busy = false;
        });
      }
      return;
    }
    if (!_busy) setState(() => _busy = true);
    try {
      final store = _store ??=
          await (widget.openStore ?? OutdoorRouteStore.open)();
      final listing = await store.list();
      final partial = <String>{};
      final unreadable = <String>{};
      if (_shortcuts) {
        // Do not expose shortcuts just because a favourite id or catalog
        // pointer exists. Read and verify the exact replayable version first.
        final byId = {for (final entry in listing.routes) entry.id: entry};
        final available = <RouteLibraryEntry>[];
        final reverse = <String>{};
        Future<void> readGroup(Iterable<String> ids, int limit) async {
          final initialCount = available.length;
          for (final id in ids.toSet()) {
            if (!mounted || available.length - initialCount >= limit) break;
            final entry = byId[id];
            if (entry == null || entry.problem != null) continue;
            try {
              final snapshot = await _readVisible(entry);
              final track = snapshot.document.outdoor;
              if (track == null ||
                  !((snapshot.published && track.draftReason == null) ||
                      track.partiallyReplayable)) {
                continue;
              }
              available.add(entry);
              if (snapshot.canReplayReverse) reverse.add(entry.id);
              if (track.partiallyReplayable) partial.add(entry.id);
            } catch (_) {
              // An unreadable individual route remains in the full library for
              // recovery; it must not look eligible for a quick start.
            }
            if (!mounted) return;
          }
        }

        final favourites = widget.settings.outdoorRouteFavorites.toSet();
        await readGroup(favourites, widget.favoriteShortcutLimit!);
        // Favourites keep their original places. Completed recent route IDs
        // have a separate small allowance and never duplicate a favourite.
        await readGroup(
          widget.settings.outdoorRouteRecent.where(
            (id) => !favourites.contains(id),
          ),
          widget.recentShortcutLimit,
        );
        if (!mounted) return;
        await widget.settings.retainOutdoorRouteMetadata(byId.keys.toSet());
        if (!mounted) return;
        setState(() {
          _entries = available;
          _partialIds = partial;
          _unreadableDrafts = const {};
          _reverseShortcutIds = reverse;
          _error = false;
          _busy = false;
        });
        return;
      }
      // Draft storage deliberately keeps incomplete tracks unpromoted.
      // Only expose them as replay candidates after validating actual assets
      // and confirming that there is a usable recorded segment.
      for (final entry in listing.routes) {
        if (entry.problem != null || entry.draftVersion == null) continue;
        try {
          final snapshot = await store.read(entry);
          if (snapshot.document.outdoor?.partiallyReplayable == true) {
            partial.add(entry.id);
          }
        } catch (_) {
          unreadable.add(entry.id);
        }
        if (!mounted) return;
      }
      if (!mounted) return;
      // Full successful catalog, not the mode-filtered list. Keep metadata for
      // blocked/draft entries; remove only truly absent stable route IDs.
      await widget.settings.retainOutdoorRouteMetadata(
        listing.routes.map((e) => e.id).toSet(),
      );
      if (!mounted) return;
      setState(() {
        _partialIds = partial;
        _unreadableDrafts = unreadable;
        _entries = switch (widget.mode) {
          OutdoorRouteListMode.all => listing.routes,
          OutdoorRouteListMode.ready =>
            listing.routes
                .where(
                  (entry) =>
                      entry.activeVersion != null ||
                      entry.problem != null ||
                      partial.contains(entry.id) ||
                      unreadable.contains(entry.id),
                )
                .toList(),
          OutdoorRouteListMode.drafts =>
            listing.routes
                .where(
                  (entry) =>
                      entry.draftVersion != null && !partial.contains(entry.id),
                )
                .toList(),
        };
        _error = false;
        _busy = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = true;
          _busy = false;
        });
      }
    }
  }

  Future<RouteSnapshot> _readVisible(RouteLibraryEntry entry) =>
      widget.mode == OutdoorRouteListMode.ready && entry.activeVersion != null
      ? _store!.store.read(entry.id, version: entry.activeVersion)
      : _store!.read(entry);

  Future<RouteSnapshot> _freshSelection(
    RouteLibraryEntry entry, {
    String? manifest,
  }) async {
    final latest = await _freshEntry(entry.id);
    bool matches(RouteLibraryEntry check) =>
        check.problem == null &&
        check.revision == entry.revision &&
        check.name == entry.name &&
        check.activeVersion == entry.activeVersion &&
        check.draftVersion == entry.draftVersion &&
        listEquals(check.versions, entry.versions);
    if (!matches(latest)) throw StateError('Recording version changed');
    final result = await _readVisible(latest);
    if (result.version !=
            (widget.mode == OutdoorRouteListMode.ready &&
                    latest.activeVersion != null
                ? latest.activeVersion
                : latest.draftVersion ?? latest.activeVersion) ||
        (manifest != null && result.manifestSha != manifest) ||
        !matches(await _freshEntry(entry.id))) {
      throw StateError('Recording changed during read');
    }
    return result;
  }

  Future<RouteLibraryEntry> _freshEntry(String id) async =>
      (await _store!.list()).routes.where((item) => item.id == id).single;

  Future<RouteSnapshot> _freshShortcut(RouteLibraryEntry entry) async {
    final latest = await _freshEntry(entry.id);
    if (!(_favorite(latest) ||
            (widget.recentShortcutLimit > 0 && _recent(latest))) ||
        latest.problem != null ||
        latest.revision != entry.revision ||
        latest.name != entry.name ||
        latest.activeVersion != entry.activeVersion ||
        latest.draftVersion != entry.draftVersion) {
      throw StateError('Saved route changed');
    }
    final snapshot = await _freshSelection(latest);
    final track = snapshot.document.outdoor;
    if (track == null ||
        !((snapshot.published && track.draftReason == null) ||
            track.partiallyReplayable)) {
      throw StateError('Saved route no longer replayable');
    }
    return snapshot;
  }

  Future<RouteSnapshot?> _freshReverse(
    RouteLibraryEntry entry,
    RouteSnapshot snapshot,
  ) async {
    final latest = await _freshEntry(entry.id);
    if (latest.revision != entry.revision || latest.problem != null) {
      return null;
    }
    final actual = await _readVisible(latest);
    if (!actual.canReplayReverse ||
        actual.version != snapshot.version ||
        actual.manifestSha != snapshot.manifestSha ||
        !setEquals(
          actual.reverseApproval?.verifiedSegments,
          snapshot.reverseApproval?.verifiedSegments,
        ) ||
        actual.reverseApproval?.confirmedAt !=
            snapshot.reverseApproval?.confirmedAt) {
      return null;
    }
    return actual;
  }

  bool _blocked(RouteLibraryEntry entry) =>
      entry.problem != null ||
      (_unreadableDrafts.contains(entry.id) &&
          !(widget.mode == OutdoorRouteListMode.ready &&
              entry.activeVersion != null));

  bool _partial(RouteLibraryEntry entry) =>
      _partialIds.contains(entry.id) &&
      !(widget.mode == OutdoorRouteListMode.ready &&
          entry.activeVersion != null);

  bool _eligible(RouteLibraryEntry entry) =>
      widget.mode != OutdoorRouteListMode.drafts &&
      !_blocked(entry) &&
      (entry.activeVersion != null || _partial(entry));

  bool _favorite(RouteLibraryEntry entry) =>
      widget.settings.outdoorRouteFavorites.contains(entry.id);

  bool _quickStart(RouteLibraryEntry entry) =>
      widget.startFavoritesImmediately &&
      widget.mode == OutdoorRouteListMode.ready &&
      _eligible(entry) &&
      (_favorite(entry) || (_shortcuts && _recent(entry)));

  bool _recent(RouteLibraryEntry entry) =>
      widget.settings.outdoorRouteRecent.contains(entry.id);

  List<({String label, List<RouteLibraryEntry> routes})> _sections() {
    final byId = {for (final entry in _entries) entry.id: entry};
    final used = <String>{};
    List<RouteLibraryEntry> preferred(List<String> ids) => [
      for (final id in ids)
        if (byId[id] case final entry? when _eligible(entry) && used.add(id))
          entry,
    ];
    final favorites = preferred(widget.settings.outdoorRouteFavorites);
    final recent = preferred(widget.settings.outdoorRouteRecent);
    if (_shortcuts) {
      return [
        if (favorites.isNotEmpty)
          (
            label: tr('收藏熟路', 'Favourite recorded walks'),
            routes: favorites.take(widget.favoriteShortcutLimit!).toList(),
          ),
        if (recent.isNotEmpty && widget.recentShortcutLimit > 0)
          (
            label: tr('最近完成重行', 'Recently completed walks'),
            routes: recent.take(widget.recentShortcutLimit).toList(),
          ),
      ];
    }
    final other = _entries.where((e) => !used.contains(e.id)).toList()
      ..sort((a, b) {
        final cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return cmp == 0 ? a.id.compareTo(b.id) : cmp;
      });
    return [
      if (favorites.isNotEmpty)
        (label: tr('收藏熟路', 'Favourite recorded walks'), routes: favorites),
      if (recent.isNotEmpty)
        (label: tr('最近完成重行', 'Recently completed walks'), routes: recent),
      if (other.isNotEmpty)
        (
          label: favorites.isEmpty && recent.isEmpty
              ? tr('全部已錄路線', 'All recorded routes')
              : tr('其他已錄路線', 'Other recorded routes'),
          routes: other,
        ),
    ];
  }

  Future<void> _preview(RouteLibraryEntry entry) async {
    if (_busy || _blocked(entry)) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    var savedRepairCopy = false;
    var attemptedGapRepair = false;
    var attemptedReverseChange = false;
    var attemptedManualCopy = false;
    var attemptedRestore = false;
    String? manualCopyId;
    var repairing = false;
    try {
      var snapshot = _shortcuts
          ? await _freshShortcut(entry)
          : await _freshSelection(entry);
      final receipt = widget.savedReview;
      if (receipt != null &&
          (entry.id != receipt.id ||
              snapshot.version != receipt.version ||
              snapshot.manifestSha != receipt.manifest)) {
        throw StateError('Saved review version changed');
      }
      var approvalEntry = entry;
      final track = snapshot.document.outdoor;
      if (!mounted) return;
      if (track == null) throw const FormatException('Not an outdoor route');
      if (receipt != null && ModalRoute.of(context)?.isCurrent != true) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (previewContext) => OutdoorRoutePreviewPage(
            name: snapshot.displayName,
            initialSection: receipt?.section,
            track: track,
            english: widget.settings.language == AppLanguage.english,
            reverseVerifiedSegments: snapshot.canReplayReverse
                ? snapshot.reverseApproval!.verifiedSegments.toSet()
                : const {},
            currentVersion: snapshot.version,
            historyVersions:
                entry.versions
                    .where((version) => version != snapshot.version)
                    .toList()
                  ..sort((a, b) => b.compareTo(a)),
            onViewHistory: (version) async {
              if (!mounted || repairing) return false;
              var attemptedHere = false;
              repairing = true;
              try {
                final latest = await _freshEntry(entry.id);
                final actual = await _readVisible(latest);
                if (latest.problem != null ||
                    latest.revision != approvalEntry.revision ||
                    latest.name != approvalEntry.name ||
                    latest.activeVersion != approvalEntry.activeVersion ||
                    latest.draftVersion != approvalEntry.draftVersion ||
                    actual.version != snapshot.version ||
                    actual.manifestSha != snapshot.manifestSha ||
                    actual.displayName != snapshot.displayName ||
                    actual.document.outdoor == null ||
                    version == actual.version) {
                  throw StateError('Source changed before historical review');
                }
                final previous = await _store!.readHistorical(latest, version);
                if (!mounted ||
                    !previewContext.mounted ||
                    ModalRoute.of(previewContext)?.isCurrent != true) {
                  return false;
                }
                final selected = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OutdoorRecordingHistoryPage(
                      version: previous.version,
                      name: previous.displayName,
                      track: previous.document.outdoor!,
                      english: widget.settings.language == AppLanguage.english,
                      onRestore:
                          OutdoorRouteStore.canRestore(previous) &&
                              actual.version ==
                                  (latest.draftVersion ?? latest.activeVersion)
                          ? () async {
                              attemptedRestore = attemptedHere = true;
                              await _store!.restoreVersion(
                                latest,
                                actual,
                                previous,
                              );
                            }
                          : null,
                    ),
                  ),
                );
                if (selected == true && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        tr(
                          '已選用第 $version 版，所有版本保留。未開始導航；回程須重新核對。',
                          'Version $version selected. History retained. Navigation not started; return review required.',
                        ),
                      ),
                    ),
                  );
                }
                // After any write attempt, leave the stale source preview.
                return selected == true || attemptedHere;
              } catch (_) {
                if (mounted &&
                    previewContext.mounted &&
                    ModalRoute.of(previewContext)?.isCurrent == true) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        tr(
                          '未能核對呢個版本。請返列表重新開啟。',
                          'Could not verify this version. Return to the list and reopen.',
                        ),
                      ),
                    ),
                  );
                }
                return attemptedHere;
              } finally {
                repairing = false;
              }
            },
            onVerifyReverse: track.replayable
                ? (indices) async {
                    attemptedReverseChange = true;
                    final latest = await _freshEntry(entry.id);
                    if (latest.revision != approvalEntry.revision ||
                        latest.problem != null) {
                      throw StateError(
                        'Route changed before return verification',
                      );
                    }
                    final updated = await _store!.setReverseApproval(
                      latest,
                      snapshot,
                      indices,
                    );
                    final latestEntry = await _freshEntry(entry.id);
                    final actual = await _readVisible(latestEntry);
                    if (actual.manifestSha != updated.manifestSha ||
                        actual.version != updated.version ||
                        actual.reverseApproval?.confirmedAt !=
                            updated.reverseApproval?.confirmedAt ||
                        !setEquals(
                          actual.reverseApproval?.verifiedSegments,
                          updated.reverseApproval?.verifiedSegments,
                        )) {
                      throw StateError(
                        'Return verification changed while saving',
                      );
                    }
                    approvalEntry = latestEntry;
                    snapshot = actual;
                    return actual.reverseApproval?.verifiedSegments.toSet() ??
                        const <int>{};
                  }
                : null,
            onSaveManualConnections: (edited) async {
              attemptedManualCopy = true;
              if (!mounted || repairing) {
                throw StateError('Route preview unavailable');
              }
              // Confirm that the exact source visible in preview is still the
              // current selected revision before creating a separate copy.
              final hybrid = track.coveredPassages.isNotEmpty;
              final latest = hybrid
                  ? approvalEntry
                  : await _freshEntry(entry.id);
              if (latest.problem != null ||
                  latest.revision != approvalEntry.revision ||
                  latest.name != approvalEntry.name ||
                  latest.activeVersion != approvalEntry.activeVersion ||
                  latest.draftVersion != approvalEntry.draftVersion) {
                throw StateError('Original route changed before copy');
              }
              final actual = hybrid
                  ? snapshot
                  : await _freshSelection(
                      latest,
                      manifest: snapshot.manifestSha,
                    );
              if (actual.version != snapshot.version ||
                  actual.manifestSha != snapshot.manifestSha ||
                  actual.displayName != snapshot.displayName) {
                throw StateError('Original route changed before copy');
              }
              final original = actual.document.outdoor!;
              Map<String, Object> originalEvidence(OutdoorTrack value) =>
                  value.toMap()..remove('manualGapConnections');
              if (jsonEncode(originalEvidence(original)) !=
                      jsonEncode(originalEvidence(edited)) ||
                  mapEquals(
                    original.manualGapConnections,
                    edited.manualGapConnections,
                  )) {
                throw StateError('Only manual gap notes may change');
              }
              // A stable new ID makes an acknowledged-late save safe to
              // retry with exactly the same annotation draft. The original
              // route and its reverse approval are never overwritten.
              manualCopyId ??= OutdoorRouteStore.newId();
              final suffix = tr('（接駁註記）', ' (continuity notes)');
              var prefix = '';
              for (final character in actual.displayName.characters) {
                if (prefix.length + character.length + suffix.length > 120) {
                  break;
                }
                prefix += character;
              }
              final copy = hybrid
                  ? await _store!.saveRevision(latest, actual, edited)
                  : await _store!.save(manualCopyId!, prefix + suffix, edited);
              if (copy.document.id !=
                      (hybrid ? actual.document.id : manualCopyId) ||
                  copy.reverseApproval != null ||
                  jsonEncode(copy.document.outdoor?.toMap()) !=
                      jsonEncode(edited.toMap())) {
                throw StateError('Copy could not be verified');
              }
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      hybrid
                          ? tr(
                              '已保存接駁註記新版本，原實錄版本仍保留。',
                              'Continuity note version saved; original recording version retained.',
                            )
                          : tr(
                              '已另存接駁註記副本，原路線不變。返回列表可查看。',
                              'Continuity note copy saved; the original is unchanged. Return to the list to view it.',
                            ),
                    ),
                  ),
                );
              }
            },
            onRepairGap: (left) async {
              if (!mounted ||
                  repairing ||
                  !OutdoorGapRepairSession.canRepair(track, left)) {
                return;
              }
              repairing = true;
              try {
                // Revalidate the exact displayed source even for a separate GPS copy.
                final latest = await _freshEntry(entry.id);
                final actual = await _readVisible(latest);
                if (latest.problem != null ||
                    latest.revision != approvalEntry.revision ||
                    latest.name != approvalEntry.name ||
                    latest.activeVersion != approvalEntry.activeVersion ||
                    latest.draftVersion != approvalEntry.draftVersion ||
                    actual.version != snapshot.version ||
                    actual.manifestSha != snapshot.manifestSha ||
                    actual.displayName != snapshot.displayName ||
                    actual.document.outdoor == null ||
                    !OutdoorGapRepairSession.canRepair(
                      actual.document.outdoor!,
                      left,
                    )) {
                  throw StateError(
                    'Original route changed before targeted repair',
                  );
                }
                if (!mounted ||
                    !previewContext.mounted ||
                    ModalRoute.of(previewContext)?.isCurrent != true) {
                  return;
                }
                final savedId = await Navigator.of(context).push<String>(
                  MaterialPageRoute(
                    builder: (_) => OutdoorGapRepairPage(
                      settings: widget.settings,
                      original: actual.document.outdoor!,
                      leftSegment: left,
                      sourceName: actual.displayName,
                      sourceEntry: track.coveredPassages.isEmpty
                          ? null
                          : latest,
                      sourceSnapshot: track.coveredPassages.isEmpty
                          ? null
                          : actual,
                      openStore: () async => _store!,
                      onWriteAttempt: () => attemptedGapRepair = true,
                      validateSource: () async {
                        final current = await _freshEntry(entry.id);
                        final saved = await _readVisible(current);
                        return current.problem == null &&
                            current.revision == latest.revision &&
                            current.name == latest.name &&
                            current.activeVersion == latest.activeVersion &&
                            current.draftVersion == latest.draftVersion &&
                            saved.version == actual.version &&
                            saved.manifestSha == actual.manifestSha &&
                            saved.displayName == actual.displayName;
                      },
                    ),
                  ),
                );
                if (savedId == null &&
                    attemptedGapRepair &&
                    mounted &&
                    previewContext.mounted &&
                    ModalRoute.of(previewContext)?.isCurrent == true) {
                  // A protected write can finish even if its acknowledgement is lost.
                  Navigator.pop(previewContext);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        tr(
                          '補錄儲存結果未確認。請喺列表核對目前路線。',
                          'Repair save not confirmed. Check the current route in the list.',
                        ),
                      ),
                    ),
                  );
                  return;
                }
                if (savedId != null && mounted) {
                  savedRepairCopy = true;
                  if (savedId == entry.id &&
                      previewContext.mounted &&
                      ModalRoute.of(previewContext)?.isCurrent == true) {
                    // This same-ID save superseded every count and action in the preview.
                    Navigator.pop(previewContext);
                  }
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        track.coveredPassages.isNotEmpty
                            ? tr(
                                '已保存補錄新版本，原實錄版本仍保留。',
                                'Repair version saved; original recording version retained.',
                              )
                            : tr(
                                '已另存補錄副本，原路線不變。返回列表可查看。',
                                'Repair copy saved; the original is unchanged. Return to the list to view it.',
                              ),
                      ),
                    ),
                  );
                }
              } catch (_) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        tr(
                          '原路線已改動或暫時未能核對。請返列表重新開啟預覽；未開始補錄。',
                          'Source changed or could not be verified. Reopen the preview; repair did not start.',
                        ),
                      ),
                    ),
                  );
                }
              } finally {
                repairing = false;
              }
            },
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _actionError = tr('暫時未能預覽呢條路線。', 'Could not preview this route.'),
        );
      }
    } finally {
      if (mounted) {
        if (_shortcuts ||
            savedRepairCopy ||
            attemptedGapRepair ||
            attemptedReverseChange ||
            attemptedManualCopy ||
            attemptedRestore) {
          await _load();
        } else {
          setState(() => _busy = false);
        }
      }
    }
  }

  Future<void> _open(RouteLibraryEntry entry) async {
    if (_busy || _blocked(entry)) return;
    // Ordinary playback is read-only. Keep the list immediately available
    // when returning. A detected stale selection or the dynamic shortcut hub
    // still requires a fresh catalogue before another selection.
    var reloadOnExit = _shortcuts;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      var snapshot = _shortcuts
          ? await _freshShortcut(entry)
          : await _freshSelection(entry);
      final outdoor = snapshot.document.outdoor;
      if (!mounted) return;
      if (widget.mode == OutdoorRouteListMode.drafts &&
          outdoor != null &&
          !outdoor.partiallyReplayable &&
          OutdoorRecorder.canResumeDraft(outdoor)) {
        final resume = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(tr('補錄戶外草稿', 'Continue an outdoor draft')),
            content: Text(
              outdoor.coveredPassages.isNotEmpty
                  ? tr(
                      '返回上次記錄嘅終點，GPS 核對後先可續錄。檢查後會保存在同一路線嘅新版本，保留舊版、相片及缺口。',
                      'Return to the last recorded point. GPS must verify it before recording. After review, save a new version of this route. Prior versions, photos and gaps are retained.',
                    )
                  : tr(
                      '要留喺上次記錄嘅終點，GPS 核對後先可續錄。會另存副本，冇移除舊草稿或補寫之前嘅空缺。',
                      'Return to the last recorded point. GPS must verify it before recording. A copy is saved; the original and any past gaps stay unchanged.',
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(tr('先睇草稿', 'Review draft')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(tr('核對位置並續錄', 'Check position and continue')),
              ),
            ],
          ),
        );
        if (!mounted || resume == null) return;
        if (resume) {
          await Navigator.of(context).push<String>(
            MaterialPageRoute(
              builder: (_) => OutdoorRecordingPage(
                settings: widget.settings,
                openStore: () async => _store!,
                resumeDraft: outdoor,
                resumeName: snapshot.displayName,
                resumeEntry: outdoor.coveredPassages.isEmpty ? null : entry,
                resumeSnapshot: outdoor.coveredPassages.isEmpty
                    ? null
                    : snapshot,
              ),
            ),
          );
          if (mounted) await _load();
          return;
        }
      }
      final startImmediately =
          _quickStart(entry) &&
          outdoor != null &&
          ((snapshot.published && outdoor.draftReason == null) ||
              outdoor.partiallyReplayable);
      var direction = OutdoorReplayDirection.forward;
      if (snapshot.canReplayReverse) {
        final selected = await showDialog<OutdoorReplayDirection>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(tr('選擇行走方向', 'Choose walking direction')),
            content: Text(
              tr(
                '「${snapshot.displayName}」已核對回程。請選擇去程或回程；未核對路段唔會提供實錄方向。',
                '"${snapshot.displayName}" has verified return sections. Choose outbound or return. Unverified sections will not provide recorded guidance.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(tr('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(dialog, OutdoorReplayDirection.forward),
                child: Text(tr('去程', 'Outbound')),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(dialog, OutdoorReplayDirection.reverse),
                child: Text(tr('回程', 'Return')),
              ),
            ],
          ),
        );
        if (selected == null || !mounted) return;
        direction = selected;
        if (direction == OutdoorReplayDirection.reverse) {
          final latest = await _freshReverse(entry, snapshot);
          if (latest == null || !mounted) {
            throw StateError('Return approval changed');
          }
          snapshot = latest;
        }
      }
      if (_shortcuts) {
        final latest = await _freshShortcut(entry);
        if (latest.version != snapshot.version ||
            latest.manifestSha != snapshot.manifestSha) {
          throw StateError('Saved route changed before opening');
        }
        snapshot = latest;
      } else {
        snapshot = await _freshSelection(entry, manifest: snapshot.manifestSha);
      }
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              widget.directionalReplayBuilder?.call(
                snapshot,
                direction,
                startImmediately,
              ) ??
              (direction == OutdoorReplayDirection.forward
                  ? widget.replayBuilder?.call(snapshot, startImmediately)
                  : null) ??
              OutdoorReplayPage(
                settings: widget.settings,
                snapshot: snapshot,
                coveredStore: _store,
                direction: direction,
                refreshForwardSnapshot:
                    direction == OutdoorReplayDirection.forward
                    ? () async {
                        try {
                          return await _freshSelection(
                            entry,
                            manifest: snapshot.manifestSha,
                          );
                        } catch (_) {
                          reloadOnExit = true;
                          rethrow;
                        }
                      }
                    : null,
                refreshReverseApproval:
                    direction == OutdoorReplayDirection.reverse
                    ? () async {
                        try {
                          final current = await _freshReverse(entry, snapshot);
                          if (current == null) reloadOnExit = true;
                          return current;
                        } catch (_) {
                          reloadOnExit = true;
                          rethrow;
                        }
                      }
                    : null,
                startImmediately: startImmediately,
                onFinished: widget.onFinished,
              ),
        ),
      );
    } catch (_) {
      // A rejected selection must never be retried against the same stale
      // library row. Refresh once, then tell the user they can check again.
      reloadOnExit = false;
      if (mounted) await _load();
      if (mounted) {
        setState(
          () => _actionError = tr(
            '暫時未能開啟呢條路線。請重新核對路線。',
            'Could not open this route. Check the route again.',
          ),
        );
      }
    } finally {
      if (mounted) {
        if (reloadOnExit) {
          await _load();
        } else {
          setState(() => _busy = false);
        }
      }
    }
  }

  Future<void> _manage(RouteLibraryEntry entry, SavedRouteAction action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      if (action == SavedRouteAction.favorite) {
        if (_eligible(entry) &&
            !await widget.settings.setOutdoorRouteFavorite(
              entry.id,
              !_favorite(entry),
            )) {
          throw StateError('Could not save local favourite');
        }
      } else if (action == SavedRouteAction.rename) {
        final name = await askSavedRouteName(context, entry.name, tr);
        if (name != null && mounted) await _store!.rename(entry, name);
      } else {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('刪除「${entry.name}」？', 'Delete "${entry.name}"?')),
            content: Text(
              tr(
                '會永久刪除整條戶外路線、全部已錄路段、路標、錄音及 ${entry.versions.length} 個已保存版本。其他路線不受影響。',
                'Permanently delete this entire outdoor route, all recorded sections, markers, audio and ${entry.versions.length} saved versions. Other routes are unaffected.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('刪除', 'Delete')),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) {
          await _store!.delete(entry);
          // Only after verified deletion; failed/aborted deletion preserves metadata.
          if (!await widget.settings.forgetOutdoorRouteMetadata(entry.id)) {
            throw StateError('Could not clear local shortcut');
          }
        }
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _actionError = tr(
            '暫時未能確認變更結果。請核對刷新後嘅列表。',
            'Could not confirm the change. Check the refreshed list.',
          ),
        );
      }
    } finally {
      if (mounted) await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.savedReview != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Semantics(
          liveRegion: true,
          child: Text(
            _actionError == null
                ? tr('路線已儲存。正在核對版本…', 'Route saved. Checking its version…')
                : tr(
                    '路線已儲存，但未能開啟相同版本嘅覆核。請返回熟悉路線重新核對。',
                    'Route saved, but the same version could not be opened for review. Reopen it in Familiar Routes.',
                  ),
          ),
        ),
      );
    }
    if (_shortcuts &&
        !_busy &&
        !_error &&
        _sections().isEmpty &&
        _actionError == null) {
      return const SizedBox.shrink();
    }
    return _content();
  }

  String _shortcutSummary(RouteLibraryEntry entry) => [
    _reverseShortcutIds.contains(entry.id)
        ? tr('點按揀去程或回程', 'Tap to choose outbound or return')
        : tr('點按核對起點', 'Tap to check the start'),
    _partial(entry)
        ? tr('有缺口；未核對路段暫停指引', 'Gaps; unverified guidance pauses')
        : tr('待實地驗證', 'Field verification pending'),
  ].join(' · ');

  Widget _content() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.showHeading)
        Semantics(
          header: true,
          child: Text(
            tr('戶外路線', 'Outdoor routes'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
      if (_actionError != null)
        Semantics(liveRegion: true, child: Text(_actionError!)),
      if (_busy && _entries.isEmpty)
        Text(tr('讀取戶外路線中…', 'Loading outdoor routes…'))
      else if (_error) ...[
        Text(
          tr(
            '暫時未能讀取戶外路線。請解鎖裝置再試。',
            'Could not load outdoor routes. Unlock the device and retry.',
          ),
        ),
        OutlinedButton(
          onPressed: _load,
          child: Text(tr('重試讀取戶外路線', 'Retry outdoor routes')),
        ),
      ] else if (_entries.isEmpty && !_shortcuts) ...[
        Text(
          widget.mode == OutdoorRouteListMode.drafts
              ? tr('未有已保存嘅戶外草稿。', 'No saved outdoor drafts.')
              : widget.mode == OutdoorRouteListMode.ready
              ? tr(
                  '未有可重行嘅熟路。同行者可以先錄路。你亦可以搜尋目的地，使用地圖步行導航。',
                  'No familiar walks ready yet. A companion can record one. You can also search for a destination and use map walking directions.',
                )
              : tr('未有已保存嘅戶外路線。', 'No saved outdoor routes.'),
        ),
        if (widget.mode == OutdoorRouteListMode.ready &&
            widget.onSearchDestination != null)
          FilledButton(
            onPressed: widget.onSearchDestination,
            child: Text(tr('搜尋戶外目的地', 'Search for an outdoor destination')),
          ),
      ] else
        for (final section in _sections()) ...[
          if (widget.mode != OutdoorRouteListMode.drafts)
            Semantics(
              header: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  section.label,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
          for (final entry in section.routes)
            Card(
              child: ListTile(
                title: Text(
                  entry.name.isEmpty
                      ? tr('未能讀取名稱', 'Name unavailable')
                      : entry.name,
                ),
                subtitle: Text(
                  _shortcuts
                      ? _shortcutSummary(entry)
                      : [
                          if (_eligible(entry) && _favorite(entry))
                            tr('已收藏', 'Favourite'),
                          if (_quickStart(entry))
                            tr('點按開始核對起點', 'Tap to check start and begin'),
                          if (_eligible(entry) && _recent(entry))
                            tr('曾完成重行', 'Previously completed'),
                          _blocked(entry)
                              ? tr(
                                  '路線資料未能核對',
                                  'Route data could not be verified',
                                )
                              : _partial(entry)
                              ? tr(
                                  '部分路段可用 · 未核對路段暫停錄路提示',
                                  'Recorded segments available · cues stop at unverified gaps',
                                )
                              : entry.activeVersion != null &&
                                    widget.mode != OutdoorRouteListMode.drafts
                              ? tr(
                                  '資料齊備可試行 · 待實地驗證',
                                  'Ready to trial · field verification pending',
                                )
                              : tr('草稿', 'Draft'),
                        ].join(' · '),
                ),
                onTap: _busy || _blocked(entry) ? null : () => _open(entry),
                onLongPress: _busy || _blocked(entry)
                    ? null
                    : () => _preview(entry),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: tr(
                        '預覽戶外路線「${entry.name}」',
                        'Preview outdoor route "${entry.name}"',
                      ),
                      onPressed: _busy || _blocked(entry)
                          ? null
                          : () => _preview(entry),
                      icon: const Icon(Icons.map_outlined),
                    ),
                    SavedRouteActions(
                      name: entry.name,
                      tr: tr,
                      enabled: !_busy,
                      allowRename: !_blocked(entry),
                      favorite: _eligible(entry) ? _favorite(entry) : null,
                      onSelected: (action) => _manage(entry, action),
                    ),
                  ],
                ),
              ),
            ),
        ],
    ],
  );
}
