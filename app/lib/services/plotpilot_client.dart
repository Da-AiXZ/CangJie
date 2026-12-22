import 'dart:async';
import 'dart:convert';
import 'dart:io';

class PlotPilotException implements Exception {
  final int statusCode;
  final String message;

  PlotPilotException(this.statusCode, this.message);

  @override
  String toString() => 'PlotPilotException($statusCode): $message';
}

/// Typed HTTP + SSE client for the local PRoot PlotPilot FastAPI service (:8005).
class PlotPilotClient {
  final String baseUrl;
  final HttpClient _http;

  PlotPilotClient({this.baseUrl = 'http://127.0.0.1:8005'})
      : _http = HttpClient()
          ..connectionTimeout = const Duration(seconds: 5);

  void dispose() {
    _http.close(force: true);
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final req = await _http.openUrl(method, uri).timeout(timeout);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      req.headers.contentType = ContentType.json;
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close().timeout(timeout);
    final raw = await res.transform(utf8.decoder).join().timeout(timeout);
    if (res.statusCode >= 400) {
      throw PlotPilotException(res.statusCode, raw);
    }
    if (raw.trim().isEmpty) return null;
    return jsonDecode(raw);
  }

  Future<Map<String, dynamic>> getHealth() async {
    final data = await _request('GET', '/health');
    return (data as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<List<Map<String, dynamic>>> listNovels() async {
    final data = await _request('GET', '/api/v1/novels/');
    if (data is List) {
      return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return const [];
  }

  Future<Map<String, dynamic>> createNovel({
    required String novelId,
    required String title,
    String author = '用户',
    String genre = '玄幻奇幻',
    String premise = '',
    int targetChapters = 100,
    int targetWordsPerChapter = 3000,
    String worldPreset = '',
    String storyStructure = '',
    String pacingControl = '',
    String writingStyle = '',
    String specialRequirements = '',
  }) async {
    final data = await _request('POST', '/api/v1/novels/', body: {
      'novel_id': novelId,
      'title': title,
      'author': author,
      'genre': genre,
      'premise': premise.isEmpty ? title : premise,
      'target_chapters': targetChapters,
      'target_words_per_chapter': targetWordsPerChapter,
      if (worldPreset.isNotEmpty) 'world_preset': worldPreset,
      if (storyStructure.isNotEmpty) 'story_structure': storyStructure,
      if (pacingControl.isNotEmpty) 'pacing_control': pacingControl,
      if (writingStyle.isNotEmpty) 'writing_style': writingStyle,
      if (specialRequirements.isNotEmpty)
        'special_requirements': specialRequirements,
    });
    return (data as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> getNovel(String novelId) async {
    final data = await _request('GET', '/api/v1/novels/${_enc(novelId)}');
    return (data as Map).cast<String, dynamic>();
  }

  Future<void> deleteNovel(String novelId) async {
    await _request('DELETE', '/api/v1/novels/${_enc(novelId)}');
  }

  Future<Map<String, dynamic>> updateNovel(
    String novelId, {
    String? title,
    String? author,
    int? targetChapters,
    int? targetWordsPerChapter,
    String? premise,
    String? genre,
    String? worldPreset,
    String? storyStructure,
    String? pacingControl,
    String? writingStyle,
    String? specialRequirements,
  }) async {
    final body = <String, dynamic>{};
    if (title != null && title.isNotEmpty) body['title'] = title;
    if (author != null && author.isNotEmpty) body['author'] = author;
    if (targetChapters != null && targetChapters > 0) {
      body['target_chapters'] = targetChapters;
    }
    if (targetWordsPerChapter != null && targetWordsPerChapter > 0) {
      body['target_words_per_chapter'] = targetWordsPerChapter;
    }
    if (premise != null && premise.isNotEmpty) body['premise'] = premise;
    if (genre != null && genre.isNotEmpty) body['genre'] = genre;
    if (worldPreset != null && worldPreset.isNotEmpty) {
      body['world_preset'] = worldPreset;
    }
    if (storyStructure != null && storyStructure.isNotEmpty) {
      body['story_structure'] = storyStructure;
    }
    if (pacingControl != null && pacingControl.isNotEmpty) {
      body['pacing_control'] = pacingControl;
    }
    if (writingStyle != null && writingStyle.isNotEmpty) {
      body['writing_style'] = writingStyle;
    }
    if (specialRequirements != null && specialRequirements.isNotEmpty) {
      body['special_requirements'] = specialRequirements;
    }
    final data = await _request('PUT', '/api/v1/novels/${_enc(novelId)}', body: body);
    return (data as Map).cast<String, dynamic>();
  }

  Future<void> ensureBible(String novelId) async {
    try {
      await _request('GET', '/api/v1/bible/novels/${_enc(novelId)}/bible');
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) {
        await _request('POST', '/api/v1/bible/novels/${_enc(novelId)}/bible', body: {
          'bible_id': 'bible_$novelId',
          'novel_id': novelId,
        });
      } else {
        rethrow;
      }
    }
  }

  Future<void> updateWorldbuilding(
    String novelId,
    Map<String, dynamic> worldbuilding,
  ) async {
    await _request('PUT', '/api/v1/novels/${_enc(novelId)}/worldbuilding', body: worldbuilding);
  }

  Future<void> bulkUpdateBible(
    String novelId,
    Map<String, dynamic> payload,
  ) async {
    await _request('PUT', '/api/v1/bible/novels/${_enc(novelId)}/bible', body: payload);
  }

  Future<void> addForeshadow(
    String novelId,
    Map<String, dynamic> payload,
  ) async {
    await _request('POST', '/api/v1/novels/${_enc(novelId)}/foreshadow-ledger', body: payload);
  }

  Future<Map<String, dynamic>> createStructureNode(
    String novelId,
    Map<String, dynamic> payload,
  ) async {
    final data = await _request(
      'POST',
      '/api/v1/novels/${_enc(novelId)}/structure/nodes',
      body: payload,
    );
    return (data as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> ensureChapter(
    String novelId,
    int chapterNumber, {
    String title = '',
  }) async {
    await _request(
      'POST',
      '/api/v1/novels/${_enc(novelId)}/chapters/$chapterNumber/ensure',
      body: {'title': title},
    );
  }

  static const Map<String, String> _worldPrimarySubkeys = {
    'core_rules': 'power_system',
    'geography': 'terrain',
    'society': 'politics',
    'culture': 'history',
    'daily_life': 'food_clothing',
  };

  static const Map<String, List<String>> _worldValidSubkeys = {
    'core_rules': ['power_system', 'physics_rules', 'magic_tech'],
    'geography': ['terrain', 'climate', 'resources', 'ecology'],
    'society': ['politics', 'economy', 'class_system'],
    'culture': ['history', 'religion', 'taboos'],
    'daily_life': ['food_clothing', 'language_slang', 'entertainment'],
  };

  static String _coerceDraftText(dynamic value) {
    if (value == null) return '';
    if (value is String) return value.trim();
    if (value is num || value is bool) return value.toString();
    if (value is List) {
      return value
          .map(_coerceDraftText)
          .where((s) => s.isNotEmpty)
          .join('；');
    }
    if (value is Map) {
      final collapsed = _collapseNumericCharMap(value);
      if (collapsed != null) return collapsed;
      return value.entries
          .map((e) {
            final v = _coerceDraftText(e.value);
            return v.isNotEmpty ? '${e.key}: $v' : '';
          })
          .where((s) => s.isNotEmpty)
          .join('；');
    }
    return value.toString().trim();
  }

  static String? _collapseNumericCharMap(Map raw) {
    if (raw.isEmpty) return null;
    final numericPattern = RegExp(r'^\d+$');
    final keys = raw.keys.map((k) => k.toString()).toList();
    if (!keys.every(numericPattern.hasMatch)) return null;
    final indexed = raw.entries.toList()
      ..sort(
        (a, b) => int.parse(a.key.toString())
            .compareTo(int.parse(b.key.toString())),
      );
    final buf = StringBuffer();
    for (final entry in indexed) {
      final val = entry.value;
      if (val is! String || val.length > 2) return null;
      buf.write(val);
    }
    final joined = buf.toString().trim();
    return joined.isEmpty ? null : joined;
  }

  /// Normalizes a 5D worldbuilding map from draft JSON for both UI rendering
  /// and PlotPilot's UpdateWorldbuildingRequest DTO schema.
  static Map<String, Map<String, String>> normalizeWorldbuildingDimensions(
    Map rawWorldbuilding, {
    bool projectToDtoSubkeys = false,
  }) {
    final numericKey = RegExp(r'^\d+$');
    final result = <String, Map<String, String>>{};
    for (final entry in rawWorldbuilding.entries) {
      final dim = entry.key.toString();
      final primaryKey = _worldPrimarySubkeys[dim] ?? 'summary';
      final raw = entry.value;
      final fields = <String, String>{};
      if (raw is String || raw is List) {
        final text = _coerceDraftText(raw);
        if (text.isNotEmpty) fields[primaryKey] = text;
      } else if (raw is Map) {
        final collapsed = _collapseNumericCharMap(raw);
        if (collapsed != null) {
          fields[primaryKey] = collapsed;
        } else {
          for (final sub in raw.entries) {
            final k = sub.key.toString();
            if (numericKey.hasMatch(k)) continue;
            final text = _coerceDraftText(sub.value);
            if (text.isNotEmpty) fields[k] = text;
          }
        }
      }
      if (fields.isEmpty) continue;
      if (!projectToDtoSubkeys) {
        result[dim] = fields;
        continue;
      }
      final valid = _worldValidSubkeys[dim];
      final dtoPrimary = _worldPrimarySubkeys[dim];
      if (valid == null || dtoPrimary == null) continue;
      final dtoOut = <String, String>{};
      final extras = <String>[];
      for (final sub in fields.entries) {
        if (valid.contains(sub.key)) {
          dtoOut[sub.key] = sub.value;
        } else {
          extras.add(
            sub.key == dtoPrimary || sub.key == 'summary'
                ? sub.value
                : '${sub.key}: ${sub.value}',
          );
        }
      }
      if (extras.isNotEmpty) {
        final existing = dtoOut[dtoPrimary] ?? '';
        dtoOut[dtoPrimary] = existing.isNotEmpty
            ? '$existing\n${extras.join('；')}'
            : extras.join('；');
      }
      if (dtoOut.isNotEmpty) result[dim] = dtoOut;
    }
    return result;
  }

  /// Normalizes `setting_type` against PlotPilot's strict `{'item', 'rule', 'location'}` enum.
  static String normalizeWorldSettingType(dynamic rawType) {
    final s = _coerceDraftText(rawType).toLowerCase();
    if (s == 'item' || s == 'rule' || s == 'location') return s;
    if (RegExp(r'(rule|law|system|规|法|制)').hasMatch(s)) {
      return 'rule';
    }
    if (RegExp(r'(item|prop|weapon|artifact|器|宝|物|装)').hasMatch(s)) {
      return 'item';
    }
    if (RegExp(r'(loc|place|region|zone|city|building|地|域|宗)').hasMatch(s)) {
      return 'location';
    }
    return 'rule';
  }

  static List<dynamic> _normalizeCharacterRelationships(Map c) {
    final relList = c['relationships'];
    if (relList is List) {
      final out = <dynamic>[];
      for (final item in relList) {
        if (item is String && item.trim().isNotEmpty) {
          out.add(item.trim());
        } else if (item is Map) {
          out.add({
            'target': (item['target'] ?? item['target_name'] ?? '').toString(),
            'relation':
                (item['relation'] ?? item['relation_type'] ?? '').toString(),
            'description':
                (item['description'] ?? item['tension'] ?? '').toString(),
          });
        }
      }
      return out;
    }
    final textRel = _coerceDraftText(c['relations']);
    if (textRel.isEmpty) return const [];
    return textRel
        .split(RegExp(r'[；;\n]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// Resolves a character summary/description across common LLM schema aliases.
  static String resolveCharacterDescription(Map character) {
    for (final key in const [
      'description',
      'summary',
      'bio',
      'profile',
      'public_profile',
      'identity',
      'personality',
      'background',
      'core_motivation',
      'motivation',
    ]) {
      final text = _coerceDraftText(character[key]);
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  /// Coerces string or alternate-key micro-beat payloads into canonical map form.
  static Map<String, dynamic>? normalizeMicroBeatMap(dynamic raw) {
    if (raw is String) {
      final desc = raw.trim();
      if (desc.isEmpty) return null;
      return {'description': desc, 'focus': 'pacing', 'target_words': 800};
    }
    if (raw is! Map) return null;
    final m = raw.cast<String, dynamic>();
    final title = _coerceDraftText(m['title']);
    var body = '';
    for (final key in const [
      'description',
      'beat',
      'summary',
      'content',
      'scene',
      'action',
      'active_action',
    ]) {
      final text = _coerceDraftText(m[key]);
      if (text.isNotEmpty) {
        body = text;
        break;
      }
    }
    final desc =
        (title.isNotEmpty && body.isNotEmpty && !body.startsWith(title))
            ? '$title：$body'
            : (body.isNotEmpty ? body : title);
    if (desc.isEmpty) return null;
    final focus = _coerceDraftText(
      m['focus'] ?? m['type'] ?? m['beat_type'],
    );
    return {
      ...m,
      'description': desc,
      'focus': focus.isNotEmpty ? focus : 'pacing',
    };
  }

  /// Deterministically commit an audited BlueprintPlanDraft JSON into PlotPilot
  /// after explicit user approval from the Plan Card UI.
  Future<Map<String, dynamic>> commitBlueprintPlan(
    Map<String, dynamic> draftJson, {
    bool autoApprove = true,
  }) async {
    final novelId = (draftJson['novel_id'] ?? '').toString().trim();
    if (novelId.isEmpty) {
      throw PlotPilotException(400, 'Plan 缺少 novel_id，无法提交到 PlotPilot');
    }
    final meta =
        (draftJson['novel_meta'] as Map?)?.cast<String, dynamic>() ?? const {};
    final ironRules =
        (draftJson['iron_rules'] as List?)?.whereType<Map>().toList() ??
            const [];
    final ironLine = ironRules.isNotEmpty
        ? '【用户核心铁律】${ironRules.map((r) => '${r['topic_key'] ?? 'rule'}: ${r['summary'] ?? ''}').join('；')}'
        : '';
    final specialCombined = [
      (meta['special_requirements'] ?? '').toString().trim(),
      ironLine,
    ].where((s) => s.isNotEmpty).join('\n');

    var exists = true;
    try {
      await getNovel(novelId);
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) {
        exists = false;
      } else {
        rethrow;
      }
    }

    var createdNovel = false;
    String? preSnapshotId;
    if (!exists) {
      await createNovel(
        novelId: novelId,
        title: (meta['title'] ?? '未命名小说').toString(),
        author: (meta['author'] ?? '用户').toString(),
        genre: (meta['genre'] ?? '网文连载').toString(),
        premise: (meta['premise'] ?? '').toString(),
        targetChapters: (meta['target_chapters'] as num?)?.toInt() ?? 100,
        targetWordsPerChapter:
            (meta['target_words_per_chapter'] as num?)?.toInt() ?? 3000,
        worldPreset: (meta['world_preset'] ?? '').toString(),
        storyStructure: (meta['story_structure'] ?? '').toString(),
        pacingControl: (meta['pacing_control'] ?? '').toString(),
        writingStyle: (meta['writing_style'] ?? '').toString(),
        specialRequirements: specialCombined,
      );
      createdNovel = true;
    } else {
      await updateNovel(
        novelId,
        title: meta['title']?.toString(),
        author: meta['author']?.toString(),
        targetChapters: (meta['target_chapters'] as num?)?.toInt(),
        targetWordsPerChapter:
            (meta['target_words_per_chapter'] as num?)?.toInt(),
        premise: meta['premise']?.toString(),
        genre: meta['genre']?.toString(),
        worldPreset: meta['world_preset']?.toString(),
        storyStructure: meta['story_structure']?.toString(),
        pacingControl: meta['pacing_control']?.toString(),
        writingStyle: meta['writing_style']?.toString(),
        specialRequirements: specialCombined.isNotEmpty ? specialCombined : null,
      );
    }
    try {
      await updateAutoApproveMode(novelId, autoApprove);

      final snap = await createSnapshot(
        novelId: novelId,
        name: 'pre-cangjie-blueprint-commit',
        description: 'Plan 终稿批量入库前自动快照',
        triggerType: 'AUTO',
      );
      preSnapshotId = snap['snapshot_id']?.toString();

    final rawWb = (draftJson['worldbuilding'] as Map?) ?? const {};
    final wb = normalizeWorldbuildingDimensions(
      rawWb,
      projectToDtoSubkeys: true,
    );
    if (wb.isNotEmpty) {
      await updateWorldbuilding(novelId, wb);
    }

    await ensureBible(novelId);
    final rawChars =
        (draftJson['characters'] as List?)?.whereType<Map>().toList() ??
            const [];
    final chars = <Map<String, dynamic>>[];
    for (var i = 0; i < rawChars.length; i++) {
      final c = rawChars[i].cast<String, dynamic>();
      final name = _coerceDraftText(c['name']);
      final resolvedName = name.isNotEmpty ? name : '角色${i + 1}';
      final desc = resolveCharacterDescription(c);
      final publicProf =
          _coerceDraftText(c['public_profile'] ?? c['identity']);
      final hiddenProf =
          _coerceDraftText(c['hidden_profile'] ?? c['hidden']);
      final motivation =
          _coerceDraftText(c['core_motivation'] ?? c['motivation']);
      final belief = _coerceDraftText(c['core_belief'] ?? c['soul']);
      final tic = _coerceDraftText(c['verbal_tic'] ?? c['voice']);
      final revealRaw = c['reveal_chapter'];
      final revealInt = revealRaw is num
          ? revealRaw.toInt()
          : int.tryParse(revealRaw?.toString() ?? '');
      chars.add({
        'id': ((c['character_id'] ?? c['id'])?.toString().trim().isNotEmpty ==
                true)
            ? (c['character_id'] ?? c['id']).toString().trim()
            : '${novelId}_char_${i + 1}',
        'name': resolvedName,
        'description': desc.isNotEmpty ? desc : resolvedName,
        'role': _coerceDraftText(c['role']).isNotEmpty
            ? _coerceDraftText(c['role'])
            : '配角',
        if (_coerceDraftText(c['gender']).isNotEmpty)
          'gender': _coerceDraftText(c['gender']),
        if (_coerceDraftText(c['age']).isNotEmpty)
          'age': _coerceDraftText(c['age']),
        if (_coerceDraftText(c['appearance']).isNotEmpty)
          'appearance': _coerceDraftText(c['appearance']),
        if (_coerceDraftText(c['personality']).isNotEmpty)
          'personality': _coerceDraftText(c['personality']),
        if (_coerceDraftText(c['background']).isNotEmpty)
          'background': _coerceDraftText(c['background']),
        if (publicProf.isNotEmpty) 'public_profile': publicProf,
        if (hiddenProf.isNotEmpty) 'hidden_profile': hiddenProf,
        if (revealInt != null && revealInt >= 1) 'reveal_chapter': revealInt,
        if (_coerceDraftText(c['inner_lack']).isNotEmpty)
          'inner_lack': _coerceDraftText(c['inner_lack']),
        if (motivation.isNotEmpty) 'core_motivation': motivation,
        if (belief.isNotEmpty) 'core_belief': belief,
        if (tic.isNotEmpty) 'verbal_tic': tic,
        if (c['moral_taboos'] is List) 'moral_taboos': c['moral_taboos'],
        if (c['voice_profile'] is Map) 'voice_profile': c['voice_profile'],
        if (c['active_wounds'] is List) 'active_wounds': c['active_wounds'],
        'relationships': _normalizeCharacterRelationships(c),
      });
    }

    final rawWs =
        (draftJson['world_settings'] as List?)?.whereType<Map>().toList() ??
            const [];
    final rawLocs =
        (draftJson['locations'] as List?)?.whereType<Map>().toList() ?? const [];
    final rawTl =
        (draftJson['timeline_notes'] as List?)?.whereType<Map>().toList() ??
            const [];
    final rawSt =
        (draftJson['style_notes'] as List?)?.whereType<Map>().toList() ??
            const [];

    final normLocs = <Map<String, dynamic>>[];
    final validLocIds = <String>{};
    for (var i = 0; i < rawLocs.length; i++) {
      final locName = _coerceDraftText(rawLocs[i]['name']);
      if (locName.isEmpty) continue;
      final locId = (rawLocs[i]['id']?.toString().trim().isNotEmpty == true)
          ? rawLocs[i]['id'].toString().trim()
          : '${novelId}_loc_${i + 1}';
      validLocIds.add(locId);
      final desc = _coerceDraftText(
        rawLocs[i]['description'] ?? rawLocs[i]['summary'] ?? rawLocs[i]['content'],
      );
      final locType = _coerceDraftText(rawLocs[i]['location_type']);
      normLocs.add({
        'id': locId,
        'name': locName,
        'location_type': locType.isNotEmpty ? locType : 'other',
        'description': desc.isNotEmpty ? desc : locName,
        if (rawLocs[i]['parent_id'] != null) 'parent_id': rawLocs[i]['parent_id'],
      });
    }
    for (final loc in normLocs) {
      final pid = loc['parent_id']?.toString();
      if (pid != null && !validLocIds.contains(pid)) {
        loc.remove('parent_id');
      }
    }

    final normWs = <Map<String, dynamic>>[];
    for (var i = 0; i < rawWs.length; i++) {
      final wsName = _coerceDraftText(rawWs[i]['name']);
      if (wsName.isEmpty) continue;
      final wsDesc = _coerceDraftText(
        rawWs[i]['description'] ??
            rawWs[i]['content'] ??
            rawWs[i]['summary'] ??
            rawWs[i]['rule'] ??
            rawWs[i]['note'],
      );
      normWs.add({
        'id': (rawWs[i]['id']?.toString().trim().isNotEmpty == true)
            ? rawWs[i]['id'].toString().trim()
            : '${novelId}_ws_${i + 1}',
        'name': wsName,
        'setting_type': normalizeWorldSettingType(rawWs[i]['setting_type']),
        'description': wsDesc.isNotEmpty ? wsDesc : wsName,
      });
    }

    final normTl = <Map<String, dynamic>>[];
    for (var i = 0; i < rawTl.length; i++) {
      final noteText = _coerceDraftText(rawTl[i]['note'] ?? rawTl[i]['time']);
      final desc = _coerceDraftText(
        rawTl[i]['description'] ?? rawTl[i]['content'],
      );
      var ev = _coerceDraftText(rawTl[i]['event'] ?? rawTl[i]['title']);
      if (ev.isEmpty) ev = noteText;
      if (ev.isEmpty && desc.isNotEmpty) {
        ev = desc.length > 48 ? desc.substring(0, 48) : desc;
      }
      if (ev.isEmpty) continue;
      final tp = _coerceDraftText(rawTl[i]['time_point']);
      normTl.add({
        'id': (rawTl[i]['id']?.toString().trim().isNotEmpty == true)
            ? rawTl[i]['id'].toString().trim()
            : '${novelId}_tl_${i + 1}',
        'event': ev,
        'time_point': tp.isNotEmpty ? tp : (noteText.isNotEmpty ? noteText : '阶段${i + 1}'),
        'description': desc.isNotEmpty ? desc : ev,
      });
    }

    final normSt = <Map<String, dynamic>>[];
    for (var i = 0; i < rawSt.length; i++) {
      final content = _coerceDraftText(
        rawSt[i]['content'] ??
            rawSt[i]['note'] ??
            rawSt[i]['rule'] ??
            rawSt[i]['summary'] ??
            rawSt[i]['description'],
      );
      if (content.isEmpty) continue;
      final cat = _coerceDraftText(rawSt[i]['category'] ?? rawSt[i]['type']);
      normSt.add({
        'id': (rawSt[i]['id']?.toString().trim().isNotEmpty == true)
            ? rawSt[i]['id'].toString().trim()
            : '${novelId}_st_${i + 1}',
        'category': cat.isNotEmpty ? cat : 'style',
        'content': content,
      });
    }

    await bulkUpdateBible(novelId, {
      'characters': chars,
      'world_settings': normWs,
      'locations': normLocs,
      'timeline_notes': normTl,
      'style_notes': normSt,
    });

    final rawFs =
        (draftJson['foreshadows'] as List?)?.whereType<Map>().toList() ??
            const [];
    if (rawFs.isNotEmpty) {
      final existingFs = await listForeshadows(novelId);
      final existingFsIds = existingFs
          .map((e) => (e['entry_id'] ?? e['id'] ?? '').toString().trim())
          .where((id) => id.isNotEmpty)
          .toSet();
      for (var i = 0; i < rawFs.length; i++) {
        final f = rawFs[i];
        final question = _coerceDraftText(
          f['question'] ?? f['hook'] ?? f['clue'] ?? f['description'],
        );
        if (question.isEmpty) continue;
        final entryId = (f['entry_id']?.toString().trim().isNotEmpty == true)
            ? f['entry_id'].toString().trim()
            : 'fsh_${i + 1}';
        if (existingFsIds.contains(entryId)) continue;
        final ch = _parseIntField(f['chapter']) ?? 1;
        await addForeshadow(novelId, {
          'entry_id': entryId,
          'chapter': ch >= 1 ? ch : 1,
          'character_id': _coerceDraftText(f['character_id']).isNotEmpty
              ? _coerceDraftText(f['character_id'])
              : (chars.isNotEmpty ? chars.first['id'].toString() : 'protagonist'),
          'question': question,
        });
        existingFsIds.add(entryId);
      }
    }

    final rawStruct =
        (draftJson['structure_nodes'] as List?)?.whereType<Map>().toList() ??
            const [];
    final rawCh =
        (draftJson['opening_chapters'] as List?)?.whereType<Map>().toList() ??
            const [];
    final sortedCh = List<Map>.from(rawCh)
      ..sort((a, b) => (_parseIntField(a['chapter_number']) ?? 1)
          .compareTo(_parseIntField(b['chapter_number']) ?? 1));

    final volumeIds = <int, String>{};
    final actIds = <int, String>{};
    final existingChapterNumbers = <int>{};
    final existingStruct = await getStructure(novelId);
    final tree = existingStruct['tree'];
    final rawNodes = (tree is Map ? tree['nodes'] : null) ??
        existingStruct['nodes'];
    void visitStructureNodes(List<dynamic> nodes) {
      for (final item in nodes.whereType<Map>()) {
        final nType = (item['node_type'] ?? '').toString();
        final numVal = _parseIntField(item['number']) ?? 0;
        final idVal = (item['id'] ?? '').toString().trim();
        if (nType == 'volume' && numVal > 0 && idVal.isNotEmpty) {
          volumeIds.putIfAbsent(numVal, () => idVal);
        } else if (nType == 'act' && numVal > 0 && idVal.isNotEmpty) {
          actIds.putIfAbsent(numVal, () => idVal);
        } else if (nType == 'chapter' && numVal > 0) {
          existingChapterNumbers.add(numVal);
        }
        final children = item['children'];
        if (children is List) {
          visitStructureNodes(children);
        }
      }
    }
    if (rawNodes is List) {
      visitStructureNodes(rawNodes);
    }

    for (final s in rawStruct.where((n) => n['node_type'] == 'volume')) {
      final volNum = (s['number'] as num?)?.toInt() ?? 1;
      if (volumeIds.containsKey(volNum)) continue;
      final res = await createStructureNode(novelId, {
        'node_type': 'volume',
        'number': volNum,
        'title': (s['title'] ?? '第$volNum卷').toString(),
        'description': (s['description'] ?? '').toString(),
      });
      final node = (res['node'] as Map?) ?? res;
      if (node['id'] != null) {
        volumeIds[volNum] = node['id'].toString();
      }
    }
    if (sortedCh.isNotEmpty && volumeIds.isEmpty) {
      final res = await createStructureNode(novelId, {
        'node_type': 'volume',
        'number': 1,
        'title': '第一卷',
        'description': _coerceDraftText(meta['premise']),
      });
      final node = (res['node'] as Map?) ?? res;
      if (node['id'] != null) {
        volumeIds[1] = node['id'].toString();
      }
    }
    for (final s in rawStruct.where((n) => n['node_type'] == 'act')) {
      final actNum = (s['number'] as num?)?.toInt() ?? 1;
      if (actIds.containsKey(actNum)) continue;
      final parentNum = (s['parent_number'] as num?)?.toInt() ?? 1;
      final res = await createStructureNode(novelId, {
        'node_type': 'act',
        'number': actNum,
        'title': (s['title'] ?? '第$actNum幕').toString(),
        'parent_id': volumeIds[parentNum],
        'description': (s['description'] ?? '').toString(),
      });
      final node = (res['node'] as Map?) ?? res;
      if (node['id'] != null) {
        actIds[actNum] = node['id'].toString();
      }
    }
    if (sortedCh.isNotEmpty && actIds.isEmpty) {
      final vol1Id =
          volumeIds[1] ?? (volumeIds.values.isNotEmpty ? volumeIds.values.first : null);
      final res = await createStructureNode(novelId, {
        'node_type': 'act',
        'number': 1,
        'title': '第一幕：开篇立局',
        'parent_id': vol1Id,
        'description': _coerceDraftText(meta['story_structure']),
      });
      final node = (res['node'] as Map?) ?? res;
      if (node['id'] != null) {
        actIds[1] = node['id'].toString();
      }
    }
    final act1Id =
        actIds[1] ?? (actIds.values.isNotEmpty ? actIds.values.first : null);

    for (final ch in sortedCh) {
      final chNum = (ch['chapter_number'] as num?)?.toInt() ?? 1;
      final chTitle = (ch['title'] ?? '第$chNum章').toString();
      await ensureChapter(novelId, chNum, title: chTitle);
      final hint = (ch['generation_hint'] ?? '').toString().trim();
      if (hint.isNotEmpty) {
        await updateChapterHint(novelId, chNum, hint);
      }
      final beatsRaw = ((ch['micro_beats'] as List?) ?? const [])
          .map(normalizeMicroBeatMap)
          .whereType<Map<String, dynamic>>()
          .toList();
      if (beatsRaw.isNotEmpty) {
        await _request(
          'PUT',
          '/api/v1/novels/${_enc(novelId)}/chapters/$chNum/micro-beats',
          body: {
            'micro_beats': [
              for (final b in beatsRaw)
                if ((b['description'] ?? '').toString().trim().isNotEmpty)
                  {
                    'description': b['description'].toString().trim(),
                    'target_words': (b['target_words'] as num?)?.toInt() ?? 800,
                    'focus': (b['focus'] ?? 'pacing').toString(),
                    'location_id': (b['location_id'] ?? '').toString(),
                    'active_action': (b['active_action'] ?? '').toString(),
                    'emotion_gap': (b['emotion_gap'] ?? '').toString(),
                    'forbidden_drift': (b['forbidden_drift'] ?? '').toString(),
                  },
            ],
          },
        );
      }
      if (act1Id != null &&
          act1Id.isNotEmpty &&
          !existingChapterNumbers.contains(chNum)) {
        final beatLines = <String>[
          if (hint.isNotEmpty) hint,
          for (var bi = 0; bi < beatsRaw.length; bi++)
            if ((beatsRaw[bi]['description'] ?? '').toString().trim().isNotEmpty)
              '${bi + 1}. [${(beatsRaw[bi]['focus'] ?? 'pacing')}] ${beatsRaw[bi]['description'].toString().trim()}',
        ];
        await createStructureNode(novelId, {
          'node_type': 'chapter',
          'number': chNum,
          'title': chTitle,
          'parent_id': act1Id,
          'description': beatLines.join('\n'),
        });
        existingChapterNumbers.add(chNum);
      }
    }

      return {
        'committed': true,
        'novel_id': novelId,
        'pre_snapshot_id': preSnapshotId,
        'characters_committed': chars.length,
        'chapters_initialized': sortedCh.length,
      };
    } catch (e) {
      if (createdNovel) {
        try {
          await deleteNovel(novelId);
        } catch (_) {
          // best-effort rollback for newly created partial novel
        }
      } else if (preSnapshotId != null && preSnapshotId.isNotEmpty) {
        throw PlotPilotException(
          e is PlotPilotException ? e.statusCode : 500,
          '立项入库中途失败（可用快照 $preSnapshotId 恢复）: $e',
        );
      }
      rethrow;
    }
  }

  Future<void> updateAutoApproveMode(String novelId, bool autoApprove) async {
    await _request(
      'PATCH',
      '/api/v1/novels/${_enc(novelId)}/auto-approve-mode',
      body: {'auto_approve_mode': autoApprove},
    );
  }

  Future<List<Map<String, dynamic>>> listChapters(String novelId) async {
    final data = await _request('GET', '/api/v1/novels/${_enc(novelId)}/chapters');
    if (data is List) {
      return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return const [];
  }

  Future<void> updateChapterContent(
    String novelId,
    int chapterNumber,
    String content,
  ) async {
    await _request(
      'PUT',
      '/api/v1/novels/${_enc(novelId)}/chapters/$chapterNumber',
      body: {'content': content},
    );
  }

  Future<void> updateChapterHint(
    String novelId,
    int chapterNumber,
    String hint,
  ) async {
    await _request(
      'PATCH',
      '/api/v1/novels/${_enc(novelId)}/chapters/$chapterNumber/hint',
      body: {'generation_hint': hint, 'hint': hint},
    );
  }

  Future<void> updateChapterMicroBeats(
    String novelId,
    int chapterNumber,
    List<String> descriptions,
  ) async {
    await _request(
      'PUT',
      '/api/v1/novels/${_enc(novelId)}/chapters/$chapterNumber/micro-beats',
      body: {
        'micro_beats': descriptions
            .where((d) => d.trim().isNotEmpty)
            .map((d) => {'description': d.trim()})
            .toList(),
      },
    );
  }

  static String _enc(String segment) => Uri.encodeComponent(segment);

  static int? _parseIntField(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  Future<Map<String, dynamic>> getBible(String novelId) async {
    try {
      final data = await _request('GET', '/api/v1/bible/novels/${_enc(novelId)}/bible');
      return (data as Map?)?.cast<String, dynamic>() ?? const {};
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) return const {};
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getKnowledge(String novelId) async {
    try {
      final data = await _request('GET', '/api/v1/novels/${_enc(novelId)}/knowledge');
      return (data as Map?)?.cast<String, dynamic>() ?? const {};
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) return const {};
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getStructure(String novelId) async {
    try {
      final data = await _request('GET', '/api/v1/novels/${_enc(novelId)}/structure');
      return (data as Map?)?.cast<String, dynamic>() ?? const {};
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) return const {};
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getCastGraph(String novelId) async {
    try {
      final data = await _request('GET', '/api/v1/novels/${_enc(novelId)}/cast');
      return (data as Map?)?.cast<String, dynamic>() ?? const {};
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) return const {};
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getWorldbuilding(String novelId) async {
    try {
      final data = await _request('GET', '/api/v1/novels/${_enc(novelId)}/worldbuilding');
      return (data as Map?)?.cast<String, dynamic>() ?? const {};
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) return const {};
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> listForeshadows(String novelId) async {
    try {
      final data = await _request('GET', '/api/v1/novels/${_enc(novelId)}/foreshadow-ledger');
      if (data is List) {
        return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
      }
      return const [];
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) return const [];
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> listTriples(String novelId) async {
    try {
      final data = await _request(
        'GET',
        '/api/v1/knowledge-graph/novels/${_enc(novelId)}/triples',
      );
      if (data is List) {
        return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
      }
      if (data is Map) {
        final direct = data['triples'];
        if (direct is List) {
          return direct.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
        }
        final inner = data['data'];
        if (inner is Map && inner['triples'] is List) {
          return (inner['triples'] as List)
              .whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList();
        }
      }
      return const [];
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) return const [];
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> listSnapshots(String novelId) async {
    try {
      final data = await _request('GET', '/api/v1/novels/${_enc(novelId)}/snapshots');
      if (data is Map && data['snapshots'] is List) {
        return (data['snapshots'] as List)
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
      }
      return const [];
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404) return const [];
      rethrow;
    }
  }

  Future<Map<String, dynamic>> createSnapshot({
    required String novelId,
    required String name,
    String triggerType = 'MANUAL',
    String? description,
  }) async {
    final data = await _request(
      'POST',
      '/api/v1/novels/${_enc(novelId)}/snapshots',
      body: {
        'trigger_type': triggerType,
        'name': name,
        if (description != null && description.isNotEmpty)
          'description': description,
      },
    );
    return (data as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<List<Map<String, dynamic>>> listBreakpoints(String novelId) async {
    try {
      final data = await _request(
        'GET',
        '/api/v1/novels/${_enc(novelId)}/macro-refactor/breakpoints',
      );
      if (data is List) {
        return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
      }
      return const [];
    } on PlotPilotException catch (e) {
      if (e.statusCode == 404 || e.statusCode == 422) return const [];
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getStoryStructure(String novelId) =>
      getStructure(novelId);

  Future<void> rollbackSnapshot(String novelId, String snapshotId) async {
    await _request(
      'POST',
      '/api/v1/novels/${_enc(novelId)}/snapshots/${_enc(snapshotId)}/rollback',
    );
  }

  Future<void> startAutopilot(
    String novelId, {
    int? maxAutoChapters,
    int? batchChapters,
    int? targetChapters,
  }) async {
    final body = <String, dynamic>{};
    if (batchChapters != null && batchChapters > 0) {
      body['batch_chapters'] = batchChapters;
    } else if (maxAutoChapters != null) {
      body['max_auto_chapters'] = maxAutoChapters;
    }
    if (targetChapters != null) body['target_chapters'] = targetChapters;
    await _request('POST', '/api/v1/autopilot/${_enc(novelId)}/start', body: body);
  }

  Future<void> stopAutopilot(String novelId) async {
    await _request('POST', '/api/v1/autopilot/${_enc(novelId)}/stop', body: {});
  }

  Future<void> resumeAutopilot(String novelId) async {
    await _request('POST', '/api/v1/autopilot/${_enc(novelId)}/resume', body: {});
  }

  Future<Map<String, dynamic>> getAiInvocation(String sessionId) async {
    final data = await _request('GET', '/api/v1/ai-invocations/${_enc(sessionId)}');
    return (data as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> resumeAiInvocation(String sessionId) async {
    final data = await _request(
      'POST',
      '/api/v1/ai-invocations/${_enc(sessionId)}/resume',
      body: {'resumed_by': 'cangjie_user'},
    );
    return (data as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> acceptAndCommitAiInvocation(
    String sessionId,
  ) async {
    final detail = await getAiInvocation(sessionId);
    final sess = (detail['session'] as Map?)?.cast<String, dynamic>() ?? const {};
    final att = (detail['attempt'] as Map?)?.cast<String, dynamic>() ?? const {};
    var dec = (detail['decision'] as Map?)?.cast<String, dynamic>() ?? const {};
    var nextAction = (detail['next_action'] ?? '').toString();
    final status = (sess['status'] ?? '').toString();

    if (status == 'awaiting_acceptance') {
      final attemptId = (att['id'] ?? '').toString().trim();
      if (attemptId.isEmpty) {
        throw PlotPilotException(400, '缺少待采纳的 attempt_id');
      }
      final acc = await _request(
        'POST',
        '/api/v1/ai-invocations/${_enc(sessionId)}/accept',
        body: {'attempt_id': attemptId, 'accepted_by': 'cangjie_user'},
      );
      if (acc is Map) {
        dec = (acc['decision'] as Map?)?.cast<String, dynamic>() ?? dec;
        nextAction = (acc['next_action'] ?? 'commit_required').toString();
      }
    }

    Map<String, dynamic> commitRes = const {};
    if (nextAction == 'commit_required' || status == 'awaiting_commit') {
      final decisionId = (dec['id'] ?? '').toString().trim();
      if (decisionId.isEmpty) {
        throw PlotPilotException(400, '缺少待提交的 decision_id');
      }
      final res = await _request(
        'POST',
        '/api/v1/ai-invocations/${_enc(sessionId)}/commits',
        body: {'decision_id': decisionId},
      );
      if (res is Map) commitRes = res.cast<String, dynamic>();
    }
    return {'adopted': true, 'session_id': sessionId, 'commit': commitRes};
  }

  Future<void> rejectAiInvocation(String sessionId) async {
    final detail = await getAiInvocation(sessionId);
    final att = (detail['attempt'] as Map?)?.cast<String, dynamic>() ?? const {};
    final attemptId = (att['id'] ?? '').toString().trim();
    if (attemptId.isEmpty) {
      throw PlotPilotException(400, '缺少 attempt_id，无法驳回');
    }
    await _request(
      'POST',
      '/api/v1/ai-invocations/${_enc(sessionId)}/reject',
      body: {'attempt_id': attemptId, 'accepted_by': 'cangjie_user'},
    );
  }

  Future<Map<String, dynamic>> getAutopilotStatus(String novelId) async {
    try {
      final data = await _request('GET', '/api/v1/autopilot/${_enc(novelId)}/status');
      return (data as Map?)?.cast<String, dynamic>() ?? const {};
    } on PlotPilotException {
      return const {};
    }
  }

  Future<Map<String, dynamic>> getLlmControl() async {
    final data = await _request('GET', '/api/v1/llm-control');
    return (data as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> saveLlmControl(Map<String, dynamic> config) async {
    final data = await _request('PUT', '/api/v1/llm-control', body: config);
    return (data as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<List<String>> fetchModels({
    required String protocol,
    required String apiKey,
    required String baseUrl,
  }) async {
    final data = await _request(
      'POST',
      '/api/v1/llm-control/models',
      body: {
        'protocol': protocol == 'deepseek' ? 'openai' : protocol,
        'api_key': apiKey,
        'base_url': baseUrl,
      },
      timeout: const Duration(seconds: 20),
    );
    if (data is Map && data['items'] is List) {
      return (data['items'] as List)
          .map((e) => e is Map ? (e['id']?.toString() ?? '') : e.toString())
          .where((id) => id.isNotEmpty)
          .toList();
    }
    return const [];
  }

  Future<Map<String, dynamic>> getKvCache() async {
    try {
      final data = await _request('GET', '/api/v1/llm-control/kv-cache');
      return (data as Map?)?.cast<String, dynamic>() ?? const {};
    } on PlotPilotException {
      return const {};
    }
  }

  Future<Map<String, dynamic>> putKvCache({
    required bool promptCacheEnabled,
    required bool intraChapterPrefixCache,
    required bool crossChapterStaticPrefixCache,
  }) async {
    final data = await _request(
      'PUT',
      '/api/v1/llm-control/kv-cache',
      body: {
        'prompt_cache_enabled': promptCacheEnabled,
        'intra_chapter_prefix_cache': intraChapterPrefixCache,
        'cross_chapter_static_prefix_cache': crossChapterStaticPrefixCache,
      },
    );
    return (data as Map?)?.cast<String, dynamic>() ?? const {};
  }

  /// Open SSE stream `/api/v1/autopilot/{novelId}/stream`.
  Stream<Map<String, dynamic>> subscribeAutopilotStream(String novelId) {
    final controller = StreamController<Map<String, dynamic>>();
    HttpClientRequest? activeReq;
    var closed = false;

    void emitDataLines(List<String> lines) {
      final dataLines = <String>[];
      void flushEvent() {
        if (dataLines.isEmpty) return;
        final payload = dataLines.join('\n').trim();
        dataLines.clear();
        if (payload.isEmpty || payload == '[DONE]') return;
        try {
          final decoded = jsonDecode(payload);
          if (decoded is Map && !controller.isClosed) {
            controller.add(decoded.cast<String, dynamic>());
          }
        } catch (_) {
          // ignore non-json heartbeat comments
        }
      }

      for (final rawLine in lines) {
        final line = rawLine.trimRight();
        if (line.isEmpty) {
          flushEvent();
          continue;
        }
        if (line.startsWith('data:')) {
          dataLines.add(line.substring(5).trimLeft());
        }
      }
      flushEvent();
    }

    () async {
      try {
        final uri = Uri.parse('$baseUrl/api/v1/autopilot/${_enc(novelId)}/stream');
        final req = await _http.getUrl(uri).timeout(const Duration(seconds: 8));
        if (closed) {
          req.abort();
          return;
        }
        activeReq = req;
        req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
        final res = await req.close().timeout(const Duration(seconds: 10));
        if (closed) {
          req.abort();
          return;
        }
        if (res.statusCode >= 400) {
          await res.drain<void>();
          if (!controller.isClosed) {
            controller.add({'type': 'stream_error', 'message': 'HTTP ${res.statusCode}'});
          }
          return;
        }
        var buffer = '';
        await for (final chunk in res.transform(utf8.decoder)) {
          if (closed) break;
          buffer += chunk;
          final parts = buffer.split('\n\n');
          buffer = parts.removeLast();
          for (final block in parts) {
            emitDataLines(block.split('\n'));
          }
        }
        if (!closed && buffer.trim().isNotEmpty) {
          emitDataLines(buffer.split('\n'));
        }
      } catch (e) {
        if (!closed && !controller.isClosed) {
          controller.add({'type': 'stream_error', 'message': e.toString()});
        }
      } finally {
        if (!controller.isClosed) await controller.close();
      }
    }();

    controller.onCancel = () {
      closed = true;
      activeReq?.abort();
    };
    return controller.stream;
  }

  /// 保存一条作者亲修的文风 Few-Shot 样本到 PlotPilot Voice Vault。
  Future<String?> addVoiceSample({
    required String novelId,
    required int chapterNumber,
    required String aiOriginal,
    required String authorRefined,
    String sceneType = 'general',
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/novels/${_enc(novelId)}/voice/samples',
      body: {
        'ai_original': aiOriginal,
        'author_refined': authorRefined,
        'chapter_number': chapterNumber,
        'scene_type': sceneType,
      },
    );
    if (res is Map) {
      return res['sample_id']?.toString();
    }
    return null;
  }

  /// 触发从指定章节开始真实重建下游演化快照。
  Future<Map<String, dynamic>> replayEvolutionFrom(
    String novelId,
    int chapterNumber, {
    String branchId = 'main',
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/novels/${_enc(novelId)}/evolution/replay-from/$chapterNumber',
      body: {'branch_id': branchId},
    );
    return res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
  }
}
