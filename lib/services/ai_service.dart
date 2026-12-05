import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/inventory.dart';
import '../models/recipe.dart';

class AiConnectionStatus {
  const AiConnectionStatus({
    required this.configured,
    required this.reachable,
    this.model,
    this.upstreamStatus = 'not_checked',
    this.supportsVision = false,
  });
  final bool configured;
  final bool reachable;
  final String? model;
  final String upstreamStatus;
  final bool supportsVision;

  String get badgeLabel {
    if (!configured) return '오프라인 · 로컬 체험 모드';
    final modelSuffix = (model != null && model!.isNotEmpty) ? ' · $model' : '';
    if (!reachable) return 'AI 설정됨 (중계 확인 필요)$modelSuffix';
    if (upstreamStatus == 'ok') return '실시간 AI 연결됨$modelSuffix';
    return 'AI 중계 준비됨$modelSuffix';
  }
}

class StorageRescueTip {
  const StorageRescueTip({required this.item, required this.tip});
  final String item;
  final String tip;
}

class ExpiringRescueBrief {
  const ExpiringRescueBrief({
    required this.summary,
    required this.suggestedPreference,
    required this.storageTips,
  });
  final String summary;
  final String suggestedPreference;
  final List<StorageRescueTip> storageTips;
}

/// Sends recipe and kitchen requests to the configured AI endpoint.
/// A proxy returns {"recipes": [...]} or {"answer": "JSON text"}.
class AiService {
  static int _recipeSequence = 0;
  static const int maxVisionImageBytes = 3 * 1024 * 1024;
  static const Set<String> allowedVisionMimes = {
    'image/jpeg',
    'image/png',
    'image/webp',
  };

  AiService({
    http.Client? client,
    String? baseUrl,
    String? apiKey,
    String? model,
    String? format,
    String? proxyToken,
  }) : _client = client ?? http.Client(),
       _baseUrl = baseUrl ?? const String.fromEnvironment('AI_BASE_URL'),
       _apiKey = apiKey ?? const String.fromEnvironment('AI_API_KEY'),
       _model = model ?? const String.fromEnvironment('AI_MODEL'),
       _proxyToken = proxyToken ?? const String.fromEnvironment('AI_PROXY_TOKEN'),
       _format =
           format ??
           const String.fromEnvironment('AI_API_FORMAT', defaultValue: 'proxy');
  final http.Client _client;
  final String _baseUrl, _apiKey, _model, _format;
  final String _proxyToken;
  bool get isConfigured => _baseUrl.trim().isNotEmpty;
  String get configuredModel => _model.trim();
  String get apiFormat => _format;
  bool get isLoopbackProxy {
    if (!isConfigured || _format != 'proxy') return false;
    final host = Uri.tryParse(_baseUrl)?.host;
    return host == '127.0.0.1' || host == 'localhost';
  }

  AiConnectionStatus get initialStatus {
    if (!isConfigured) {
      return const AiConnectionStatus(configured: false, reachable: false);
    }
    if (_format != 'proxy') {
      return AiConnectionStatus(
        configured: true,
        reachable: true,
        model: configuredModel.isEmpty ? null : configuredModel,
        upstreamStatus: 'ok',
        supportsVision: true,
      );
    }
    return AiConnectionStatus(
      configured: true,
      reachable: false,
      model: configuredModel.isEmpty ? null : configuredModel,
    );
  }

  void dispose() => _client.close();

  Future<AiConnectionStatus> checkConnectionStatus() async {
    if (!isConfigured) {
      return const AiConnectionStatus(configured: false, reachable: false);
    }
    final uri = Uri.tryParse(_baseUrl);
    if (uri == null || !['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      return AiConnectionStatus(
        configured: true,
        reachable: false,
        model: configuredModel.isEmpty ? null : configuredModel,
      );
    }
    if (_format != 'proxy') {
      final hasCreds = _model.trim().isNotEmpty && _apiKey.trim().isNotEmpty;
      return AiConnectionStatus(
        configured: true,
        reachable: hasCreds,
        model: configuredModel.isEmpty ? null : configuredModel,
        upstreamStatus: hasCreds ? 'ok' : 'not_checked',
        supportsVision: hasCreds,
      );
    }
    try {
      final healthUri = Uri(
        scheme: uri.scheme,
        userInfo: uri.userInfo,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        path: '/health',
      );
      final response = await _client.get(healthUri).timeout(const Duration(seconds: 3));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map) {
          final upstream = decoded['upstream'] is Map
              ? decoded['upstream'] as Map
              : const {};
          final caps = decoded['capabilities'] is Map
              ? decoded['capabilities'] as Map
              : const {};
          final limits = decoded['limits'] is Map
              ? decoded['limits'] as Map
              : const {};
          final remaining = limits['remaining'];
          final budgetAvailable = remaining is! num || remaining > 0;
          final model = decoded['model'] is String && (decoded['model'] as String).trim().isNotEmpty
              ? (decoded['model'] as String).trim()
              : (configuredModel.isEmpty ? null : configuredModel);
          return AiConnectionStatus(
            configured: true,
            reachable: decoded['ready'] == true && budgetAvailable,
            model: model,
            upstreamStatus: upstream['status'] is String
                ? upstream['status'] as String
                : 'not_checked',
            supportsVision: caps['vision'] == true,
          );
        }
      }
    } catch (_) {
      // Non-blocking status check: offline or proxy not yet started.
    }
    return AiConnectionStatus(
      configured: true,
      reachable: false,
      model: configuredModel.isEmpty ? null : configuredModel,
    );
  }

  /// Returns validated JSON data, never executes a proposed action.
  Future<Map<String, dynamic>> requestStructured(
    String prompt, {
    bool jsonObject = true,
  }) async {
    if (!isConfigured) throw StateError('제공받은 AI API 연결 설정이 필요합니다.');
    final uri = Uri.tryParse(_baseUrl);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      throw StateError('AI 요청 주소를 확인해주세요.');
    }
    if (!['proxy', 'response', 'chat'].contains(_format)) {
      throw StateError('지원하지 않는 AI 응답 형식입니다.');
    }
    if (_format != 'proxy' && _model.isEmpty) {
      throw StateError('제공받은 모델 설정이 필요합니다.');
    }
    final body = switch (_format) {
      'response' => {
        'model': _model,
        'input': prompt,
        'store': false,
        'max_output_tokens': 4000,
        if (jsonObject) 'text': {'format': {'type': 'json_object'}},
      },
      'chat' => {
        'model': _model,
        'messages': [
          {'role': 'user', 'content': prompt},
        ],
        if (jsonObject) 'response_format': {'type': 'json_object'},
      },
      _ => {'text': prompt, if (jsonObject) 'jsonObject': true},
    };
    final encodedBody = utf8.encode(jsonEncode(body));
    if (_format == 'proxy' && encodedBody.length > 128 * 1024) {
      throw StateError('요청에 담긴 정보가 너무 많아요. 사용할 재료나 질문의 범위를 줄여주세요.');
    }
    final response = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            if (_apiKey.isNotEmpty) 'Authorization': 'Bearer $_apiKey',
            if (_format == 'proxy' && _proxyToken.isNotEmpty) 'x-itkan-client': _proxyToken,
          },
          body: encodedBody,
        )
        .timeout(const Duration(seconds: 45));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(_httpFailureMessage('AI 요청', response.statusCode));
    }
    final payload = _extractPayload(
      jsonDecode(utf8.decode(response.bodyBytes)),
    );
    if (payload is! Map) throw const FormatException('AI 응답을 검증할 수 없습니다.');
    return Map<String, dynamic>.from(payload);
  }

  /// Sends a multimodal Vision request (prompt + image) and returns validated JSON.
  Future<Map<String, dynamic>> requestStructuredWithImage(
    String prompt, {
    required Uint8List imageBytes,
    String mimeType = 'image/jpeg',
  }) async {
    if (!isConfigured) throw StateError('제공받은 AI API 연결 설정이 필요합니다.');
    if (imageBytes.isEmpty) {
      throw const FormatException('분석할 사진 데이터가 비어 있어요.');
    }
    if (imageBytes.length > maxVisionImageBytes) {
      throw const FormatException('사진 용량이 너무 커요. 3MB 이하의 사진으로 다시 시도해주세요.');
    }
    if (!allowedVisionMimes.contains(mimeType)) {
      throw const FormatException('JPG, PNG, WebP 사진만 분석할 수 있어요.');
    }
    final uri = Uri.tryParse(_baseUrl);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      throw StateError('AI 요청 주소를 확인해주세요.');
    }
    if (!['proxy', 'response', 'chat'].contains(_format)) {
      throw StateError('지원하지 않는 AI 응답 형식입니다.');
    }
    if (_format != 'proxy' && _model.isEmpty) {
      throw StateError('제공받은 모델 설정이 필요합니다.');
    }
    final imageDataUrl = 'data:$mimeType;base64,${base64Encode(imageBytes)}';
    final body = switch (_format) {
      'response' => {
        'model': _model,
        'input': [
          {
            'role': 'user',
            'content': [
              {'type': 'input_text', 'text': prompt},
              {'type': 'input_image', 'image_url': imageDataUrl},
            ],
          },
        ],
        'store': false,
        'max_output_tokens': 4000,
        'text': {'format': {'type': 'json_object'}},
      },
      'chat' => {
        'model': _model,
        'messages': [
          {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': prompt},
              {
                'type': 'image_url',
                'image_url': {'url': imageDataUrl},
              },
            ],
          },
        ],
        'response_format': {'type': 'json_object'},
      },
      _ => {
        'text': prompt,
        'imageDataUrl': imageDataUrl,
        'jsonObject': true,
      },
    };
    final encodedBody = utf8.encode(jsonEncode(body));
    if (_format == 'proxy' && encodedBody.length > 5 * 1024 * 1024) {
      throw const FormatException('사진 용량이 너무 커요. 더 작은 사진으로 다시 시도해주세요.');
    }
    final response = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            if (_apiKey.isNotEmpty) 'Authorization': 'Bearer $_apiKey',
            if (_format == 'proxy' && _proxyToken.isNotEmpty) 'x-itkan-client': _proxyToken,
          },
          body: encodedBody,
        )
        .timeout(const Duration(seconds: 60));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(_httpFailureMessage('AI 사진 분석', response.statusCode));
    }
    final payload = _extractPayload(
      jsonDecode(utf8.decode(response.bodyBytes)),
    );
    if (payload is! Map) throw const FormatException('AI 사진 분석 응답을 검증할 수 없습니다.');
    return Map<String, dynamic>.from(payload);
  }

  String _httpFailureMessage(String action, int status) => switch (status) {
    401 || 403 => '$action 인증에 실패했어요 ($status). AI 설정과 로컬 중계를 확인해주세요. 재고는 변경되지 않았습니다.',
    413 => '$action 요청 용량이 너무 커요 ($status). 사진이나 범위를 줄여 다시 시도해주세요. 재고는 변경되지 않았습니다.',
    429 => '$action 요청 한도 또는 동시 요청 제한에 도달했어요 ($status). 잠시 후 다시 시도해주세요. 재고는 변경되지 않았습니다.',
    _ => '$action 실패 ($status). 재고는 변경되지 않았습니다.',
  };

  /// Generates practical storage extension tips and a rescue meal angle for D-0..D-3 items.
  Future<ExpiringRescueBrief> rescueExpiring(
    List<InventoryBatch> expiringBatches, {
    List<String> allergies = const [],
  }) async {
    final safeBatches = allergies.isEmpty
        ? expiringBatches
        : expiringBatches
              .where((b) => !nameMatchesAllergies(b.name, allergies))
              .toList();
    if (safeBatches.isEmpty) {
      throw ArgumentError(
        expiringBatches.isEmpty
            ? '임박 재료가 없어요.'
            : '제외 성분 설정을 반영하면 구출할 임박 재료가 없어요.',
      );
    }
    final items = safeBatches
        .take(10)
        .map(
          (b) => {
            'name': b.name,
            'quantity': b.quantityLabel,
            'storage': b.storageType.label,
            'daysRemaining': b.daysRemaining(),
            'expiryStatus': b.expiryStatus.name,
          },
        )
        .toList();
    final payload = await requestStructured('''다음은 소비기한이 3일 이내로 임박한 냉장고 재료입니다.
재료를 버리지 않고 알뜰하게 쓰기 위한 짧은 구출 브리핑을 JSON으로만 반환하세요.
형식: {"summary":"한 줄 핵심 요약(50자 이내)","suggestedPreference":"임박 재료 중 잘 어울리는 재료를 중심으로 한 현실적인 한국 가정식 한 끼 조건 한 줄","storageTips":[{"item":"재료명","tip":"남았을 때 손질·보관 연장 팁 1문장"}]}
규칙:
- item은 입력 목록에 있는 재료명만 사용하세요.
- 서로 맛과 조리법이 어울리지 않는 재료(예: 두부와 우유, 김치와 유제품·과일 등)를 한 요리에 억지로 섞으라고 제안하지 마세요. 가장 시급하거나 잘 어울리는 조합 기준으로 현실적인 요리 방향만 제안하세요.
- 섭취 안전성을 단정하거나 소비기한이 늘어난다고 보장하지 말고, 손질·소분·냉동 등 실용 보관 팁만 안내하세요.
- 알레르기 제외 성분(${jsonEncode(allergies)})을 사용하는 제안은 피하세요.
임박 재료 목록: ${jsonEncode(items)}''');
    final summary = payload['summary'];
    final suggestedPreference = payload['suggestedPreference'];
    final rawTips = payload['storageTips'];
    if (summary is! String ||
        summary.trim().isEmpty ||
        suggestedPreference is! String ||
        suggestedPreference.trim().isEmpty ||
        rawTips is! List) {
      throw const FormatException('임박 재료 구출 제안을 읽지 못했어요.');
    }
    final allowedNames = safeBatches.map((b) => ingredientKey(b.name)).toSet();
    final tips = <StorageRescueTip>[];
    for (final entry in rawTips) {
      if (entry is! Map) continue;
      final item = entry['item'];
      final tip = entry['tip'];
      if (item is String &&
          tip is String &&
          item.trim().isNotEmpty &&
          tip.trim().isNotEmpty &&
          allowedNames.contains(ingredientKey(item))) {
        tips.add(StorageRescueTip(item: item.trim(), tip: tip.trim()));
      }
    }
    return ExpiringRescueBrief(
      summary: summary.trim(),
      suggestedPreference: suggestedPreference.trim(),
      storageTips: tips,
    );
  }

  List<Map<String, dynamic>> _recommendationInventory(
    List<InventoryBatch> batches,
  ) {
    Map<String, dynamic> row(InventoryBatch b) => {
      'name': b.name,
      if (b.quantityMode == QuantityMode.measured) ...{
        'quantity': b.quantity,
        'unit': b.unit,
      } else
        'stockLevel': b.stockLevel.name,
      if (b.daysRemaining() case final days?) ...{
        'daysRemaining': days,
        'expiryStatus': b.expiryStatus.name,
      },
    };
    final individual = [
      for (final b in batches) {'batchId': b.id, ...row(b)},
    ];
    if (utf8.encode(jsonEncode(jsonEncode(individual))).length <= 96 * 1024) {
      return individual;
    }
    // The model needs the available quantity and date, not every purchase ID.
    // Preserve distinct dates, units and stock levels while combining like rows.
    final grouped =
        <
          (String, QuantityMode, String, int?, ExpiryStatus, StockLevel?),
          Map<String, dynamic>
        >{};
    for (final b in batches) {
      final level = b.quantityMode == QuantityMode.status ? b.stockLevel : null;
      final key = (
        b.name,
        b.quantityMode,
        b.unit,
        b.daysRemaining(),
        b.expiryStatus,
        level,
      );
      final existing = grouped[key];
      if (existing == null) {
        grouped[key] = row(b);
      } else if (level == null) {
        existing['quantity'] = (existing['quantity'] as double) + b.quantity;
      }
    }
    return grouped.values.toList();
  }

  /// Null selection uses all active inventory. An explicit selection sends only
  /// those batch IDs (not every batch sharing a name). Empty, stale or inactive
  /// selections fail before HTTP so the request cannot silently broaden scope.
  /// Optional [priorityBatchIds] keeps full active inventory visible while
  /// prioritizing realistic dishes that each use at least one priority item.
  Future<List<Recipe>> recommend(
    List<InventoryBatch> batches, {
    List<String> allergies = const [],
    List<String> excludedIngredients = const [],
    int servings = 1,
    int maxMinutes = 30,
    String preferences = '',
    String equipment = '',
    Set<String>? selectedBatchIds,
    Set<String>? priorityBatchIds,
  }) async {
    if (servings < 1 || maxMinutes < 1) {
      throw ArgumentError('인분과 조리 시간은 1 이상이어야 합니다.');
    }
    // A passed recorded date is not a safety diagnosis. Exclude it from the
    // available supply until the user checks and corrects the inventory entry.
    final active = batches.where((batch) => batch.isAvailableForUse).toList();
    if (selectedBatchIds != null) {
      if (selectedBatchIds.isEmpty) {
        throw ArgumentError.value(
          selectedBatchIds,
          'selectedBatchIds',
          '요리에 사용할 재료를 선택해주세요.',
        );
      }
      final activeIds = active.map((batch) => batch.id).toSet();
      if (!activeIds.containsAll(selectedBatchIds)) {
        throw ArgumentError.value(
          selectedBatchIds,
          'selectedBatchIds',
          '선택한 재료가 없거나 모두 사용됐거나 표시 기한이 지났어요. 재고의 날짜·보관 상태를 확인하고 다시 선택해주세요.',
        );
      }
    }
    final scopedBatches = selectedBatchIds == null
        ? active
        : active.where((batch) => selectedBatchIds.contains(batch.id)).toList();
    final priorityBatches = (selectedBatchIds == null && priorityBatchIds != null)
        ? active
              .where(
                (batch) =>
                    priorityBatchIds.contains(batch.id) &&
                    (allergies.isEmpty ||
                        !nameMatchesAllergies(batch.name, allergies)),
              )
              .toList()
        : const <InventoryBatch>[];
    final priorityNames = priorityBatches.map((b) => b.name.trim()).toSet();
    final inventory = _recommendationInventory(scopedBatches);
    final scopeInstruction = selectedBatchIds != null
        ? '사용자가 선택한 재료만 보유 재고로 간주하세요. 선택한 모든 재료명을 각 요리의 필수 재료에 동일한 이름으로 포함하세요. 목록 밖 재료를 보유했다고 가정하지 마세요. 추가로 필요한 재료는 추천 이유와 재료 목록에서 구분하세요.'
        : priorityBatches.isNotEmpty
        ? '전체 보유 재고를 기준으로 추천하되, 다음 우선 소진(임박) 재료를 먼저 활용하세요: ${jsonEncode(priorityNames.toList())}. 각 요리는 우선 소진 재료 중 서로 잘 어울리는 1개 이상을 필수 재료로 사용하세요. 서로 맛과 조리법이 어울리지 않는 임박 재료(예: 찌개·반찬 재료와 유제품·과일·디저트류 등)를 한 요리에 억지로 모두 섞지 말고, 메뉴별로 어울리는 임박 재료와 다른 보유 재고를 자연스럽게 조합하세요.'
        : '전체 보유 재고를 기준으로 추천하세요.';
    // 도구 조건에 전자레인지가 없으면 전자레인지 규칙을 빼서 '(전자레인지용)' 메뉴 쏠림을 막음
    final microwaveRule = equipment.contains('전자레인지')
        ? '사용자가 전자레인지만 사용한다고 한 경우 가스불·팬·지짐·볶기·오븐 단계는 금지합니다. 실제 전자레인지 조리에 맞는 용기와 짧은 가열 구간·중간 섞기·상태 확인을 단계에 적으세요. 출력과 양에 따른 권장 시간을 구분하고 특히 달걀 등은 충분히 익었는지 확인하도록 안내하세요. 전자레인지에서 금속 용기나 껍데기째 달걀을 사용하도록 제안하지 마세요. 도구에 맞지 않는 조리법 이름만 바꿔 제안하지 마세요.'
        : '';
    final prompt =
        '''보유 재료를 활용할 요리를 최대 3개 추천하세요. $servings 인분, $maxMinutes 분 이하입니다.
$scopeInstruction
요리 품질 규칙:
- 실제로 한국 가정에서 흔히 맛있게 해 먹는 검증된 현실적인 요리(한식 가정식·대중적인 일상 요리·간편식 등)만 추천하세요.
- 서로 맛과 조리법이 어울리지 않는 재료를 억지로 한 요리에 섞는 창작 괴식(예: 국·찌개 재료와 유제품·과일·디저트류의 억지 조합)은 절대 제안하지 마세요.
- 3개 요리를 제안할 때는 국/찌개, 볶음/조림/구이, 덮밥/면/간편식처럼 서로 다른 스타일로 다양하게 구성하세요.
- 보유 재고의 주재료를 자연스럽게 살리고, 기본 양념(식용유·소금·후추·간장·물 등) 외에 추가 구매가 과도하게 필요한 요리는 피하세요.
선호 조건: ${jsonEncode(preferences)}
사용 가능한 조리 도구: ${jsonEncode(equipment)}
$microwaveRule
알레르기 제외 성분: ${jsonEncode(allergies)}
이번 요청에서 반드시 제외할 재료: ${jsonEncode(excludedIngredients)}
재고: ${jsonEncode(inventory)}
현재 날짜: ${DateTime.now().toIso8601String()}
임박 재료를 우선하되 미상 날짜를 추정하지 마세요. daysRemaining이 음수인 재료는 표시 기한이 지난 상태이며 신선하거나 안전하다고 단정하지 마세요. 선택 재료에 포함되어 있으면 추천 이유에 기한 경과와 사용 전 제품 표시·보관 상태 확인 필요를 명시하세요. expiryStatus의 actual/estimated/unknown을 구분하고 추정 날짜를 확정 기한으로 말하지 마세요. 재고를 수정하거나 실행했다고 말하지 마세요.
출력은 JSON 객체 {"recipes":[{"title":"요리명","servings":1,"minutes":20,"reason":"추천 이유","ingredients":[{"name":"재료명","quantity":100,"unit":"g","optional":false}],"steps":["조리 단계"],"allergens":["확인된 성분"],"allergensKnown":false}]} 만 반환하세요.
재료 수량을 알 수 없으면 quantity는 null, unit은 ""로 표시하세요(예: 소금 약간). 재료명은 가능한 한 입력 재고명과 일치시키세요. 팩/개를 g/ml로 임의 환산하지 마세요.
조리 단계에서 실제 사용하는 모든 재료를 ingredients에 빠짐없이 적으세요. 식용유·소금·후추·물 등 양념도 생략하지 마세요. ingredients에 없는 재료를 단계에서 새로 사용하지 마세요. 재고에 없는 재료는 보유하지 않은 것으로 간주하고, 추가로 필요한 재료명을 reason에 명시하세요. 재료를 선택 사항으로 표기할 때만 단계에서도 생략 가능하다고 설명하세요.
확인된 알레르기 성분이 있는 요리는 제외하세요. 알레르기 안전을 보장하지 마세요. 출처 URL을 생성하지 마세요.''';
    final payload = await requestStructured(prompt);
    if (payload['recipes'] is! List) {
      throw const FormatException('AI 응답에서 레시피 목록을 찾지 못했어요.');
    }
    final entries = payload['recipes'] as List;
    if (entries.length > 3) {
      throw const FormatException('추천은 최대 3개까지 받을 수 있어요. 다시 요청해주세요.');
    }
    final requestId =
        'ai-recipe-${DateTime.now().microsecondsSinceEpoch}-${_recipeSequence++}';
    final inventoryNames = scopedBatches.map((b) => b.name.trim()).toSet();
    String inventoryName(String name) {
      final trimmed = name.trim();
      if (inventoryNames.contains(trimmed)) return trimmed;
      final matches = inventoryNames
          .where(
            (candidate) => ingredientKey(candidate) == ingredientKey(trimmed),
          )
          .toList();
      return matches.length == 1 ? matches.single : trimmed;
    }

    Recipe parseRecipe((int, dynamic) entry) {
      final e = entry.$2;
      if (e is! Map) throw const FormatException('레시피 형식을 확인할 수 없어요.');
      final normalizedIngredients = e['ingredients'] is List
          ? (e['ingredients'] as List).map((ingredient) {
              if (ingredient is! Map || ingredient['name'] is! String) {
                return ingredient;
              }
              final name = ingredient['name'] as String;
              return {
                ...ingredient,
                'name': inventoryName(name),
                // 물은 부족 재료·장보기 대상이 아니므로 선택 재료로 취급
                if (name.trim() == '물' && !inventoryNames.contains('물'))
                  'optional': true,
              };
            }).toList()
          : e['ingredients'];
      final usedNames = normalizedIngredients is List
          ? normalizedIngredients
                .whereType<Map>()
                .map((m) => m['name'])
                .whereType<String>()
                .map(ingredientKey)
                .toSet()
          : const <String>{};
      final preferredIds = selectedBatchIds != null
          ? selectedBatchIds.toList()
          : priorityBatches.isNotEmpty
          ? priorityBatches
                .where((b) => usedNames.contains(ingredientKey(b.name)))
                .map((b) => b.id)
                .toList()
          : <String>[];
      return Recipe.fromJson({
        ...Map<String, dynamic>.from(e),
        if (e['ingredients'] is List) 'ingredients': normalizedIngredients,
        'id': '$requestId-${entry.$1}',
        // Generated claims cannot establish complete allergen knowledge.
        'allergensKnown': false,
        'preferredBatchIds': preferredIds,
      }, sourceOverride: 'ai');
    }

    // 형식이 깨진 레시피 하나 때문에 정상 레시피까지 버리지 않도록 개별 파싱
    final recipes = <Recipe>[];
    FormatException? parseError;
    for (final entry in entries.indexed) {
      try {
        recipes.add(parseRecipe(entry));
      } on FormatException catch (e) {
        parseError ??= e;
      }
    }
    if (recipes.isEmpty && parseError != null) throw parseError;
    final selectedKeys = scopedBatches.map((b) => ingredientKey(b.name)).toSet();
    final priorityKeys = priorityNames.map(ingredientKey).toSet();
    final excluded = excludedIngredients.map(ingredientKey).toSet();
    final validated = <Recipe>[];
    FormatException? firstViolation;
    for (final recipe in recipes) {
      if (recipe.ingredients.any(
        (i) => excluded.contains(ingredientKey(i.name)),
      )) {
        firstViolation ??= const FormatException(
          '제외한 재료가 수정안에 포함되어 있어 적용하지 않았어요. 다시 요청해주세요.',
        );
        continue;
      }
      if (recipe.servings != servings || recipe.minutes > maxMinutes) {
        firstViolation ??= const FormatException(
          'AI가 인분·시간 조건을 지키지 않았어요. 조건을 유지한 채 다시 요청해주세요.',
        );
        continue;
      }
      if (selectedBatchIds != null &&
          !recipe.ingredients
              .where((i) => !i.optional)
              .map((i) => ingredientKey(i.name))
              .toSet()
              .containsAll(selectedKeys)) {
        firstViolation ??= const FormatException(
          '선택한 재료를 사용하는 요리가 아니에요. 다시 요청해주세요.',
        );
        continue;
      }
      if (priorityKeys.isNotEmpty &&
          !recipe.ingredients
              .where((i) => !i.optional)
              .any((i) => priorityKeys.contains(ingredientKey(i.name)))) {
        firstViolation ??= const FormatException(
          '임박 재료를 활용하는 요리가 아니에요. 다시 요청해주세요.',
        );
        continue;
      }
      validated.add(recipe);
    }
    if (recipes.isNotEmpty && validated.isEmpty && firstViolation != null) {
      throw firstViolation;
    }
    return validated.where((r) => !hasDeclaredAllergen(r, allergies)).toList();
  }

  dynamic _extractPayload(dynamic data) {
    if (data is! Map) throw const FormatException('AI 응답 형식이 올바르지 않아요.');
    if (data['recipes'] is List ||
        data['command'] is Map ||
        data['plan'] is List ||
        data['summary'] is String ||
        data['reply'] is String ||
        data['candidates'] is List ||
        data['intake'] is List) {
      return data;
    }
    String text = '';
    if (_format == 'proxy' && data['answer'] is String) text = data['answer'];
    if (_format == 'chat' &&
        data['choices'] is List &&
        (data['choices'] as List).isNotEmpty) {
      final first = data['choices'][0];
      if (first is Map &&
          first['message'] is Map &&
          first['message']['content'] is String) {
        text = first['message']['content'];
      }
    }
    if (_format == 'response' && data['output'] is List) {
      for (final entry in data['output']) {
        if (entry is! Map ||
            entry['type'] != 'message' ||
            entry['content'] is! List) {
          continue;
        }
        for (final content in entry['content']) {
          if (content is Map &&
              content['type'] == 'output_text' &&
              content['text'] is String) {
            text += content['text'] as String;
          }
        }
      }
    }
    text = text.trim();
    final fenced = RegExp(r'```(?:json)?\s*([\s\S]*?)\s*```').firstMatch(text);
    if (fenced != null) {
      text = fenced.group(1)!.trim();
    } else if (text.startsWith('```')) {
      text = text
          .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
          .replaceFirst(RegExp(r'\s*```$'), '')
          .trim();
    }
    if (text.isEmpty) {
      throw const FormatException('AI 응답을 읽지 못했어요. 다시 시도해주세요.');
    }
    try {
      return jsonDecode(text);
    } on FormatException {
      final start = text.indexOf('{');
      final end = text.lastIndexOf('}');
      if (start >= 0 && end > start) {
        return jsonDecode(text.substring(start, end + 1));
      }
      throw const FormatException('AI 응답을 읽지 못했어요. 다시 시도해주세요.');
    }
  }

  static const Map<String, Set<String>> _allergenGroups = {
    '대두': {
      '대두', '콩', '두부', '순두부', '연두부', '두유', '유부', '콩나물', '간장', '진간장', '국간장',
      '양조간장', '된장', '청국장', '쌈장', '고추장', '콩기름', '대두유', 'soy', 'soybean', 'tofu',
    },
    '난류': {
      '달걀', '계란', '난류', '알류', '계란흰자', '달걀흰자', '계란노른자', '달걀노른자', '달걀물',
      '계란물', '유정란', '반숙란', '구운란', '특란', '대란', '메추리알', '마요네즈', 'egg', 'eggs',
    },
    '우유': {
      '우유', '유제품', '치즈', '모짜렐라', '체다', '파마산', '크림치즈', '버터', '생크림', '휘핑크림',
      '요거트', '요구르트', '연유', '분유', '크림', 'milk', 'dairy', 'cheese', 'butter', 'cream',
    },
    '밀': {
      '밀', '밀가루', '중력분', '강력분', '박력분', '빵', '식빵', '빵가루', '파스타', '스파게티', '면',
      '우동면', '소면', '라면', '국수', '만두피', '부침가루', '튀김가루', 'wheat', 'flour',
    },
    '땅콩': {'땅콩', '땅콩버터', '피넛', 'peanut', 'peanuts'},
    '견과류': {'호두', '아몬드', '잣', '캐슈넛', '피스타치오', '헤이즐넛', '마카다미아', 'walnut', 'almond'},
    '갑각류': {'갑각류', '새우', '꽃게', '게', '게맛살', '크래미', '랍스터', 'shrimp', 'crab', 'prawn'},
    '어패류': {'조개', '굴', '전복', '홍합', '바지락', '오징어', '문어', '낙지', '고등어', '멸치', '참치', '연어'},
    '돼지고기': {'돼지고기', '돼지', '삼겹살', '목살', '앞다리살', '항정살', '베이컨', '햄', '소시지', 'pork', 'bacon', 'ham'},
    '소고기': {'소고기', '쇠고기', '한우', '차돌박이', '불고기', '양지', 'beef'},
    '닭고기': {'닭고기', '닭', '닭가슴살', '닭다리', '치킨', 'chicken'},
    '복숭아': {'복숭아', 'peach'},
    '토마토': {'토마토', '방울토마토', '케첩', '토마토소스', 'tomato'},
    '메밀': {'메밀', '메밀면', '소바', 'buckwheat'},
    '참깨': {'참깨', '깨', '통깨', '참기름', '들깨', 'sesame'},
  };

  static Set<String> _allergenTokens(String value) {
    final cleaned = value.trim().toLowerCase();
    if (cleaned.isEmpty) return const {};
    final compact = cleaned.replaceAll(RegExp(r'\s+'), '');
    final parts = cleaned
        .split(RegExp(r'[\s,()/·+]+'))
        .where((p) => p.isNotEmpty)
        .toSet();
    return {compact, ...parts};
  }

  static String _canonicalAllergen(String token) {
    for (final entry in _allergenGroups.entries) {
      if (entry.value.contains(token)) return entry.key;
    }
    return token;
  }

  static bool nameMatchesAllergies(String name, List<String> allergies) {
    if (allergies.isEmpty) return false;
    final targetGroups = <String>{};
    final targetRaw = <String>{};
    for (final allergy in allergies) {
      for (final token in _allergenTokens(allergy)) {
        targetRaw.add(token);
        targetGroups.add(_canonicalAllergen(token));
      }
    }
    final itemTokens = _allergenTokens(name);
    for (final token in itemTokens) {
      final group = _canonicalAllergen(token);
      if (targetGroups.contains(group) || targetRaw.contains(token)) return true;
      for (final g in targetGroups) {
        final members = _allergenGroups[g];
        if (members != null &&
            members.any((m) => m.length >= 2 && token.contains(m))) {
          return true;
        }
      }
      if (targetRaw.any((raw) => raw.length >= 2 && token.contains(raw))) {
        return true;
      }
    }
    return false;
  }

  static bool hasDeclaredAllergen(Recipe recipe, List<String> allergies) {
    if (allergies.isEmpty) return false;
    return recipe.allergens.any((a) => nameMatchesAllergies(a, allergies)) ||
        recipe.ingredients.any((i) => nameMatchesAllergies(i.name, allergies));
  }

  static List<Recipe> get demoRecipes => [
    Recipe(
      id: 'demo-tofu-kimchi',
      title: '두부 김치찌개',
      source: 'demo',
      servings: 1,
      minutes: 20,
      reason: '두부를 먼저 활용하고 보유한 김치와 대파를 함께 사용할 수 있어요.',
      ingredients: const [
        RecipeIngredient(name: '두부', quantity: 150, unit: 'g'),
        RecipeIngredient(name: '김치', quantity: 200, unit: 'g'),
        RecipeIngredient(name: '대파', quantity: 20, unit: 'g'),
        RecipeIngredient(name: '물', quantity: 300, unit: 'ml', optional: true),
      ],
      steps: const [
        '두부 150g을 먹기 좋은 크기로 썰고 대파 20g을 송송 썰어주세요.',
        '냄비에 김치 200g과 물 300ml를 넣고 끓여주세요.',
        '두부를 넣고 약불에서 끓여주세요. 상태를 보며 물을 보충하세요.',
        '대파를 넣고 한 번 더 끓인 뒤 간을 확인하면 완성이에요.',
      ],
      generatedAt: DateTime(2026, 11, 6),
      allergens: const ['대두'],
      allergensKnown: false,
    ),
  ];
}
