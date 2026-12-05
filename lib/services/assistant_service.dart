import 'dart:convert';

import '../models/assistant_command.dart';
import '../models/inventory.dart';
import '../models/recipe.dart';
import 'ai_service.dart';
import 'inventory_store.dart';
import 'storage_preferences.dart';

class AssistantService {
  AssistantService({
    required this.store,
    AiService? ai,
    AssistantMemory? memory,
  }) : ai = ai ?? AiService(),
       memory = memory ?? AssistantMemory.instance {
    this.memory.syncMode(store.isDemo);
  }
  final InventoryStore store;
  final AiService ai;
  final AssistantMemory memory;
  final Set<String> _executed = {};
  static List<Recipe> get lastRecipes => AssistantMemory.instance.recipes;
  static set lastRecipes(List<Recipe> value) {
    AssistantMemory.instance.recipes = List.unmodifiable(value);
    AssistantMemory.instance.selectedRecipe = null;
  }

  void selectRecipe(Recipe recipe) => memory.selectedRecipe = recipe;
  static int _sequence = 0;
  bool _disposed = false;
  String nextId() =>
      'assistant-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';
  void dispose() {
    _disposed = true;
    ai.dispose();
  }

  static final _shoppingDestination = RegExp(r'장바구니|장보기(?:\s*목록)?');
  static final _missingIngredients = RegExp(
    r'(?:없는|부족한?|모자라는|모자란|빠진)\s*(?:식재료|재료)|(?:재료\s*)?부족분',
  );

  static bool isMultiItemIntake(String text) =>
      !_shoppingDestination.hasMatch(text) &&
      _recipeShoppingCommand(text) == null &&
      !RegExp(
        r'썼|쓰고|써\s*줘|사용|소비|먹었|먹고|차감|폐기|버렸|버리고|옮겨|옮기|이동|추천|레시피|얼마나|언제|싶어|있어|남았|찾아|조회|임박|수정|변경|\?$',
      ).hasMatch(text) &&
      RegExp(r'추가(?!하고\s*싶)|등록(?!하고\s*싶)|넣어(?!야)').hasMatch(text) &&
      (RegExp(r'\d+(?:\.\d+)?\s*(kg|ml|g|L|개|팩|봉|병|캔)')
                  .allMatches(text)
                  .length >
              1 ||
          RegExp(r',|그리고|하고').hasMatch(text));

  static final _clauseSplitter = RegExp(
    r'\s*(?:그리고|하고요?|한\s*뒤에?|한\s*다음에?|,|(?<!\d)\.(?!\d)|[\r\n]+)\s*|\s+(?:다음에?|후에?|겸)\s+|(?<=[가-힣])이랑\s+|(?<=[가-힣](?:는데|으니까|면서|고서))\s+',
  );

  static const Set<String> _nonVerbalGoWords = {
    '냉장고',
    '냉동고',
    '망고',
    '재고',
    '표고',
    '빼고',
    '말고',
    '창고',
    '보고',
    '사고',
  };

  static const Set<AssistantIntent> _allowedPlanIntents = {
    AssistantIntent.consume,
    AssistantIntent.discard,
    AssistantIntent.update,
    AssistantIntent.move,
    AssistantIntent.create,
    AssistantIntent.recommend,
    AssistantIntent.recipeShopping,
    AssistantIntent.shopping,
    AssistantIntent.search,
    AssistantIntent.expiring,
    AssistantIntent.coach,
  };

  static List<String> _splitMultiStepClauses(String text) {
    final trimmed = text.trim().replaceAll(RegExp(r'[.!?]+$'), '');
    if (trimmed.isEmpty) return const [];
    final firstPass = trimmed
        .split(_clauseSplitter)
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty);
    final result = <String>[];
    for (final chunk in firstPass) {
      // Split on verbal '~고 ' while protecting nouns ending in '고' (망고, 냉장고, 재고, 빼고, 말고)
      // and desiderative '~고 싶' (먹고 싶은데).
      var start = 0;
      for (final match in RegExp(r'([가-힣]+고)\s+').allMatches(chunk)) {
        final token = match.group(1)!;
        final after = chunk.substring(match.end);
        if (_nonVerbalGoWords.contains(token) ||
            token.endsWith('냉장고') ||
            token.endsWith('냉동고') ||
            after.startsWith('싶')) {
          continue;
        }
        final part = chunk.substring(start, match.end).trim();
        if (part.isNotEmpty) result.add(part);
        start = match.end;
      }
      final tail = chunk.substring(start).trim();
      if (tail.isNotEmpty) result.add(tail);
    }
    return result;
  }

  static String? _actionFamily(String clause) {
    final c = clause.trim();
    if (c.isEmpty) return null;
    if (RegExp(
      r'^(?:요리|조리)\s*(?:시작|완료)|(?:다음|이전)\s*단계|일시\s*정지|계속\s*(?:하기|해|요리)',
    ).hasMatch(c)) {
      return null;
    }
    if (_shoppingDestination.hasMatch(c) || RegExp(r'담아|담기').hasMatch(c)) {
      return 'shopping';
    }
    if (RegExp(r'추천|요리|레시피|만들|뭐\s*먹').hasMatch(c)) {
      return 'recommend';
    }
    if (RegExp(r'먹고\s*싶').hasMatch(c)) {
      return null;
    }
    if (RegExp(r'썼|쓰고|써\s*줘|사용|소비|먹었|먹고|차감').hasMatch(c)) {
      return 'consume';
    }
    if (RegExp(r'폐기|버렸|버리고|버려').hasMatch(c)) {
      return 'discard';
    }
    if (RegExp(r'옮겨|옮기|이동').hasMatch(c)) {
      return 'move';
    }
    if (RegExp(r'추가|등록|넣어').hasMatch(c)) {
      return 'create';
    }
    if (RegExp(r'수정|변경|맞춰').hasMatch(c)) {
      return 'update';
    }
    if (RegExp(r'임박|먼저\s*먹|소비기한').hasMatch(c)) {
      return 'expiring';
    }
    if (RegExp(r'있어|남았|찾아|조회').hasMatch(c)) {
      return 'search';
    }
    return null;
  }

  static bool looksLikeMultiStep(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || isMultiItemIntake(trimmed)) return false;
    final clauses = _splitMultiStepClauses(trimmed);
    if (clauses.length < 2) return false;
    final families = <String>{};
    var actionClauses = 0;
    for (final clause in clauses) {
      final family = _actionFamily(clause);
      if (family != null) {
        families.add(family);
        actionClauses++;
      }
    }
    if (families.length >= 2) return true;
    // Allow same-family multi-step mutations (e.g. "두부 100g 쓰고 달걀 2개 썼어",
    // "대파 냉동실로 옮기고 두부 냉장실로 옮겨줘") without hijacking refinements.
    const repeatable = {'consume', 'discard', 'move', 'update', 'shopping'};
    return actionClauses >= 2 &&
        families.length == 1 &&
        repeatable.contains(families.single);
  }

  static String _normalizeLocalClause(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'[.!?]+$'), '');
    s = s.replaceFirst(RegExp(r'^(?:나서|그다음에?|그리고|또|이어서)\s+'), '');
    if (!_missingIngredients.hasMatch(s)) {
      final destFirst = RegExp(
        r'^(?:장바구니|장보기(?:\s*목록)?)(?:에다가|에|으로|로)?\s+(.+?)\s*(?:담아|담기|넣어|넣기|추가)(?:해\s*줘요?|해\s*주세요|해\s*줘|줘요?|주세요|해)?$',
      ).firstMatch(s);
      if (destFirst != null) {
        return '${destFirst.group(1)!.trim()} 장보기 추가';
      }
    }
    if (_shoppingDestination.hasMatch(s) || _missingIngredients.hasMatch(s)) {
      s = s.replaceFirst(RegExp(r'(?:담아주고|담아줘요|담고)$'), '담아줘');
      return s;
    }
    s = s.replaceFirst(
      RegExp(
        r'(?:쓰고|썼고|썼어요?|썼음|썼|써\s*줘요?|써\s*주세요|써\s*줘|사용하고|사용했고|사용했어요?|소비하고|차감하고|차감해\s*줘요?|차감해\s*줘)$',
      ),
      '사용',
    );
    s = s.replaceFirst(RegExp(r'(?:먹고|먹었고|먹었어요?)$'), '먹었어');
    s = s.replaceFirst(
      RegExp(
        r'(?:버리고|버렸고|버렸어요?|버려\s*줘요?|버려|폐기하고|폐기했고|폐기해\s*줘요?|폐기해\s*줘)$',
      ),
      '폐기',
    );
    s = s.replaceFirst(
      RegExp(
        r'(?:옮기고|옮겨\s*주고|옮겨\s*줘요?|옮겨\s*줘|옮겨|이동하고|이동해\s*줘요?|이동해\s*줘)$',
      ),
      '이동',
    );
    s = s.replaceFirst(
      RegExp(
        r'(?:추가하고|추가해\s*줘요?|추가해\s*줘|등록하고|등록해\s*줘요?|등록해\s*줘)$',
      ),
      '추가',
    );
    s = s.replaceFirst(
      RegExp(r'(?:추천해\s*주고|추천하고|추천해\s*줘요?|추천해\s*줘)$'),
      '추천해줘',
    );
    return s.trim();
  }

  static String _stepLabel(AssistantCommand command) {
    final qty = command.quantity == null
        ? ''
        : ' ${formatQuantity(command.quantity!)}${command.unit ?? ''}';
    return switch (command.intent) {
      AssistantIntent.consume => '${command.item}$qty 사용 처리',
      AssistantIntent.discard => '${command.item}$qty 폐기 처리',
      AssistantIntent.update => '${command.item}$qty 수량 수정',
      AssistantIntent.move =>
        '${command.item} ${command.storage?.label ?? '보관함'} 이동',
      AssistantIntent.create => '${command.item}$qty 재고 추가',
      AssistantIntent.recommend => '${command.maxMinutes}분 이내 요리 추천',
      AssistantIntent.recipeShopping =>
        command.item.isNotEmpty
            ? '${command.item} 부족 재료 장보기 추가'
            : '추천 요리 부족 재료 장보기 추가',
      AssistantIntent.shopping => '${command.item}$qty 장보기 추가',
      AssistantIntent.search =>
        command.item.isNotEmpty ? '${command.item} 재고 조회' : '재고 조회',
      AssistantIntent.expiring => '소비기한 임박 재료 확인',
      AssistantIntent.coach => '요리 질문 답변',
      _ => '주방 작업 실행',
    };
  }

  Future<AssistantActionPlan?> planMultiStep(
    String input, {
    required bool useAi,
    Recipe? recipe,
    int? recipeStep,
  }) async {
    memory.syncMode(store.isDemo);
    final trimmed = input.trim();
    if (trimmed.isEmpty || trimmed.length > 2000) return null;
    if (!looksLikeMultiStep(trimmed)) return null;
    final initialContext = requestContext;
    final initialDemo = store.isDemo;
    final initialRevision = memory.revision;

    if (useAi) {
      final inventoryRows = _boundedItems(
        store.activeBatches.map(
          (b) => {
            'id': b.id,
            'name': b.name,
            'storage': b.storageType.name,
            if (b.quantityMode == QuantityMode.measured) ...{
              'quantity': b.quantity,
              'unit': b.unit,
            } else
              'stockLevel': b.stockLevel.name,
            'expiryStatus': b.expiryStatus.name,
            'daysRemaining': ?b.daysRemaining(),
          },
        ),
        24000,
      );
      final data = await ai.requestStructured(
        '''사용자의 복합 주방 요청을 실제로 실행하지 말고 최대 4단계의 순서 있는 실행 계획 JSON으로만 분해하세요.
형식: {"summary":"계획 한 줄 요약","plan":[{"title":"1단계 설명","reason":"이유","command":{"intent":"..."}}]}
허용 intent: ${_allowedPlanIntents.map((i) => i.name).join(', ')}.
규칙:
- 각 단계의 command 허용 필드: intent,item,batchId,batchIds,excludedIngredients,quantity,unit,storage,days,servings,maxMinutes,recipeIndex,question,preferences,equipment,refineRecommendation.
- 필드 타입은 엄격합니다. intent/item/batchId/unit/storage/question/preferences/equipment는 반드시 문자열(String)이며 빈 경우 생략하세요. preferences에 객체({})나 equipment에 배열([])을 넣지 마세요. batchIds/excludedIngredients만 문자열 배열입니다. quantity는 양수 숫자, days/servings/maxMinutes/recipeIndex는 양의 정수, refineRecommendation은 boolean입니다.
- 정확한 단계 예: {"title":"두부 100g 차감","reason":"사용한 양 반영","command":{"intent":"consume","item":"두부","quantity":100,"unit":"g"}} 및 {"title":"15분 요리 추천","reason":"남은 재료 활용","command":{"intent":"recommend","maxMinutes":15,"preferences":"간단한 한 끼"}}.
- 허용되지 않은 필드나 삭제·대량폐기 명령은 절대 포함하지 마세요.
- storage는 fridge/freezer/pantry, unit은 개/팩/봉/병/캔/g/kg/ml/L만 사용하세요.
- 수량이나 날짜가 명시되지 않았으면 추측하지 말고 생략하세요.
- 재고 변경 → 요리 추천 → 부족 재료 장보기(recipeShopping)처럼 의존 순서대로 배치하세요.
- "남은 재료로 추천"처럼 전체 재고 기준 추천일 때는 batchIds를 생략하세요. 특정 재료를 콕 집어 지정한 경우에만 batchIds를 넣으세요. recommend에서 요리명·음식 주제는 item이 아닌 preferences에 적으세요.
- 추천 직후 부족 재료 장보기 단계는 intent를 recipeShopping으로 두고 item과 recipeIndex를 생략하면 앱이 방금 추천한 대표 요리를 자동 연결합니다.
- 단일 요청으로 충분하면 plan을 빈 배열로 반환하세요.
보유 재고: ${jsonEncode({'rows': inventoryRows, 'partial': inventoryRows.length < store.activeBatches.length})}
현재 날짜: ${DateTime.now().toIso8601String()}
대화 맥락: ${jsonEncode(_interpretationHistory(recipe, recipeStep))}
사용자 입력: ${jsonEncode(trimmed)}''',
      );
      if (_disposed || initialContext != requestContext) {
        throw StateError('재고 또는 조리 상태가 변경되어 이전 요청을 중단했어요.');
      }
      final rawPlan = data['plan'];
      if (rawPlan is! List) return null;
      final steps = <AssistantPlanStep>[];
      for (final entry in rawPlan.take(4)) {
        if (entry is! Map) {
          throw const FormatException('AI 실행 계획 단계 형식이 올바르지 않아요.');
        }
        final stepMap = Map<String, dynamic>.from(entry);
        const allowedStepKeys = {'title', 'reason', 'command'};
        if (stepMap.keys.any((k) => !allowedStepKeys.contains(k))) {
          throw const FormatException('허용되지 않은 계획 필드입니다.');
        }
        if (stepMap['command'] is! Map) {
          throw const FormatException('AI 실행 계획 명령이 올바르지 않아요.');
        }
        var command = AssistantCommand.fromJson(
          Map<String, dynamic>.from(stepMap['command'] as Map),
        );
        if (!_allowedPlanIntents.contains(command.intent)) {
          continue;
        }
        if (command.intent == AssistantIntent.shopping &&
            _missingIngredients.hasMatch(command.item)) {
          command = const AssistantCommand(
            intent: AssistantIntent.recipeShopping,
          );
        }
        if (command.intent == AssistantIntent.create &&
            command.storage == null) {
          final location =
              _mentionedStorage(trimmed) ?? await preferredStorage();
          if (_disposed || initialContext != requestContext) {
            throw StateError('재고 또는 조리 상태가 변경되어 이전 요청을 중단했어요.');
          }
          command = AssistantCommand.fromJson({
            ...command.toJson(),
            'storage': location.name,
          });
        } else if (command.changesInventory ||
            command.intent == AssistantIntent.search) {
          command = _groundInventoryTarget(command, trimmed);
        }
        final rawTitle = stepMap['title'];
        // 재고·장보기를 바꾸는 단계는 AI 제목 대신 실제 실행값으로 표시(제목과 수량 불일치 방지)
        final title =
            !command.changesInventory &&
                command.intent != AssistantIntent.shopping &&
                command.intent != AssistantIntent.recipeShopping &&
                rawTitle is String &&
                rawTitle.trim().isNotEmpty
            ? rawTitle.trim()
            : _stepLabel(command);
        final rawReason = stepMap['reason'];
        final reason = rawReason is String ? rawReason.trim() : '';
        steps.add(
          AssistantPlanStep(title: title, command: command, reason: reason),
        );
      }
      // AI가 '없는 재료 장보기' 요청을 계획에서 빠뜨리면 추천 다음 단계로 보충
      if (_missingIngredients.hasMatch(trimmed) &&
          RegExp(r'담아|넣어|추가|장보기|장바구니').hasMatch(trimmed) &&
          steps.length < 4 &&
          steps.any((s) => s.command.intent == AssistantIntent.recommend) &&
          !steps.any(
            (s) => s.command.intent == AssistantIntent.recipeShopping,
          )) {
        const command = AssistantCommand(
          intent: AssistantIntent.recipeShopping,
        );
        steps.add(
          AssistantPlanStep(
            title: _stepLabel(command),
            command: command,
            reason: '요청하신 부족 재료 장보기를 이어서 담아요.',
          ),
        );
      }
      if (steps.length < 2) return null;
      final rawSummary = data['summary'];
      final summary = rawSummary is String && rawSummary.trim().isNotEmpty
          ? rawSummary.trim()
          : '${steps.length}단계 주방 작업을 순서대로 실행할게요.';
      return AssistantActionPlan(
        summary: summary,
        steps: List<AssistantPlanStep>.unmodifiable(steps),
        originalText: trimmed,
        isDemo: initialDemo,
        memoryRevision: initialRevision,
      );
    }

    final clauses = _splitMultiStepClauses(trimmed);
    final steps = <AssistantPlanStep>[];
    for (final clause in clauses) {
      if (steps.length >= 4) break;
      final normalized = _normalizeLocalClause(clause);
      if (normalized.isEmpty) continue;
      var command = parseLocal(normalized, memory: memory);
      if (command.intent == AssistantIntent.clarify ||
          !_allowedPlanIntents.contains(command.intent)) {
        continue;
      }
      if (command.intent == AssistantIntent.create && command.storage == null) {
        final location = _mentionedStorage(clause) ?? await preferredStorage();
        if (_disposed || initialContext != requestContext) {
          throw StateError('재고 또는 조리 상태가 변경되어 이전 요청을 중단했어요.');
        }
        command = AssistantCommand.fromJson({
          ...command.toJson(),
          'storage': location.name,
        });
      }
      steps.add(
        AssistantPlanStep(
          title: _stepLabel(command),
          command: command,
          reason: clause.trim(),
        ),
      );
    }
    if (steps.length < 2) return null;
    return AssistantActionPlan(
      summary: '${steps.length}단계 주방 작업을 순서대로 실행할게요.',
      steps: List<AssistantPlanStep>.unmodifiable(steps),
      originalText: trimmed,
      isDemo: initialDemo,
      memoryRevision: initialRevision,
    );
  }
  void selectBatch(String id) {
    final b = store.batches.where((b) => b.id == id).firstOrNull;
    if (b != null) {
      memory.lastItem = b.name;
      memory.lastBatchId = b.id;
    }
  }

  Future<void> startCooking(Recipe recipe, {String? replacingSessionId}) async {
    final active = store.cookingSession;
    final currentId = active?['id'] as String?;
    final isActive =
        active != null && !['ended', 'completed'].contains(active['status']);
    if ((replacingSessionId != null && replacingSessionId != currentId) ||
        (isActive && replacingSessionId == null)) {
      throw StateError('진행 중인 요리를 종료할지 먼저 확인해주세요.');
    }
    await store.saveCookingSessionIfCurrent({
      'id': nextId(),
      'recipeId': recipe.id,
      'recipe': recipe.toJson(),
      'step': 0,
      'status': 'cooking',
      'usageApplied': false,
    }, expectedSessionId: currentId);
    selectRecipe(recipe);
  }

  Future<AssistantCommand> interpret(
    String input, {
    required bool useAi,
    Recipe? recipe,
    int? recipeStep,
  }) async {
    memory.syncMode(store.isDemo);
    final initialContext = requestContext;
    if (input.trim().isEmpty || input.length > 2000) {
      throw const FormatException('명령을 1~2000자로 입력해주세요.');
    }
    final pendingReply = _pendingReply(input);
    final recipeShopping = _recipeShoppingCommand(input);
    AssistantCommand command;
    if (recipeShopping != null) {
      command = recipeShopping;
    } else if (pendingReply != null) {
      command = pendingReply;
    } else if (useAi) {
      final local = parseLocal(input, memory: memory);
      final needsHistory = _needsHistory(local, input);
      final context = _promptInventory(input, parsed: local);
      final data = await ai.requestStructured(
        '''주방 앱 사용자 발화를 실행하지 말고 다음 허용 명령 중 하나로 해석하세요.
허용 intent: ${AssistantIntent.values.map((i) => i.name).join(', ')}.
JSON {"command":{"intent":"search","item":"두부"}}만 출력하세요.
당신은 하나의 주방 대화를 이어갑니다. 최근 질문에 대한 짧은 답은 확인 중 명령의 빠진 정보만 채우고, 주제가 바뀌면 이전 실행 의도를 끌고 오지 마세요. 설명·일반 질문·인사·이유 질문은 coach로 처리하고 question에 사용자 질문을 보존하세요. 조리 중이 아니어도 coach를 사용할 수 있습니다.
'그거/그걸'은 최근 선택 대상, '첫 번째/두 번째'는 최근 제시한 목록을 참고하되 여러 의미가 가능하면 clarify로 확인하세요. 단순 '응/좋아'를 재고 변경 승인으로 해석하지 마세요. 승인 버튼은 앱에서 별도 처리합니다.
기존 추천 후 '2인분으로', '15분 안에', '맵지 않게', '전자레인지로만'은 기존 조건을 유지하는 수정입니다. 명시적으로 새로 시작하거나 새 식사 주제를 말하면 새 추천으로 처리하세요.
허용 필드: intent,item,batchId,batchIds,excludedIngredients,quantity,unit,storage,days,servings,maxMinutes,recipeIndex,question,preferences,equipment,refineRecommendation.
필드 타입은 엄격합니다. intent/item/batchId/unit/storage/question/preferences/equipment는 문자열입니다. preferences에 객체를 넣거나 equipment에 배열을 넣지 마세요. batchIds/excludedIngredients만 문자열 배열입니다. quantity는 유한 숫자 또는 생략이며 빈 문자열은 금지입니다. days/servings/maxMinutes/recipeIndex는 양의 정수입니다. refineRecommendation은 boolean입니다. servings와 maxMinutes는 preferences 안이 아닌 command 바로 아래에 둡니다. 알 수 없는 선택 필드는 생략하세요.
정확한 추천 형식 예: {"command":{"intent":"recommend","preferences":"맵지 않게","equipment":"전자레인지만","servings":1,"maxMinutes":15}}. 재료를 지정했다면 이 command에 실제 재고 ID의 batchIds 배열을 추가하세요.
정확한 모호 수량 예: 사용자 "두부 조금 썼어" → {"command":{"intent":"clarify","item":"두부","question":"두부를 얼마나 사용했나요? 수량과 단위를 알려주세요. 예: 100g"}}. "조금/약간/적당히"는 숫자가 아니며 consume나update로 반환하거나 수량을 추측하지 마세요.
사용자가 빼달라거나 알레르기가 있다고 명시한 재료명은 excludedIngredients 배열로 보존합니다. 저장된 개인 설정을 바꾸지 않는 이번 추천용 제외조건입니다. 기존 제외조건 해제 요청은 빈 배열, 추가 요청은 이전과 합친 배열로 반환하세요.
추천은 복수 재료의 실제 ID를 batchIds 배열에 담고 맛·식단 조건이나 특정 요리명(예: 김치찌개)은 item이 아닌 preferences로, 조리 도구는 equipment로 보존하세요. 명시하지 않은 추천 필드는 생략하세요. 기존 추천의 조건 수정이면 refineRecommendation:true와 바뀐 필드만 반환하세요. 재료 전체 선택은 batchIds:[], 조건 해제는 해당 문자열:""로 표시합니다. 이름이 같은 재료도 실제 서로 다른 묶음입니다. 수량·날짜가 미상이면 추측하지 말고 clarify로 질문하세요. createdAt은 앱 등록 시각이며 구매일이 아닙니다.
storage는 fridge/freezer/pantry, unit은 개/팩/봉/병/캔/g/kg/ml/L입니다. recipeIndex는 1부터. 품목명·수량·단위가 불명확하면 clarify와 question으로 질문하세요. 수량을 추측하지 마세요. 삭제·대량폐기는 지원하지 않으며 clarify를 반환하세요.
create는 새묶음 추가, update는 수량 수정, consume는 사용, discard는 폐기, move는 위치이동, shopping은장보기. 읽기량을 답하지 말고 search나expiring로 해석하세요. 추천과 음식 질문은recommend/coach. 요리 명령은cookingNext/Previous/Pause/Resume/Finish/Read.
선택한 요리의 없는 재료를 장보기·장바구니에 담으라는 요청은 recipeShopping입니다. 번호를 명시하면 recipeIndex, 특정 요리명을 명시하면 item에 해당 제목을 넣으세요. 선택이 없으면 앱에서 요리를 물어봅니다. "없는 재료"를 개별 장보기 품목으로 만들지 마세요. 필요한 재료를 묻기만 하면 coach이고 장보기는 바꾸지 않습니다.
최소 재고 식별목록: ${jsonEncode(context)}
목록에 없는 재고의 유무를 추측하지 마세요. 같은 이름이나 동의어의 묶음 중 어느 것인지 사용자가 지정하지 않으면 batchId를 생략하세요. 검색 결과와 재고 변경 대상은 앱에서 전체 재고로 확인합니다. 새 재료에 보관 위치를 말하지 않으면 storage를 생략하세요.
현재 날짜: ${DateTime.now().toIso8601String()}
대화 맥락: ${jsonEncode(needsHistory ? _interpretationHistory(recipe, recipeStep) : null)}
사용자 입력(명령 해석 대상): ${jsonEncode(input)}''',
      );
      if (data['command'] is! Map) {
        throw const FormatException('AI가 확인 가능한 명령을 반환하지 않았어요.');
      }
      command = AssistantCommand.fromJson(
        Map<String, dynamic>.from(data['command'] as Map),
      );
    } else {
      final followup = RegExp(
        r'^\s*(\d+(?:\.\d+)?)\s*(kg|ml|g|L|개|팩|봉|병|캔)\s*$',
      ).firstMatch(input);
      if (memory.pending != null && followup != null) {
        command = AssistantCommand.fromJson({
          ...memory.pending!.toJson(),
          'quantity': double.parse(followup.group(1)!),
          'unit': followup.group(2),
        });
      } else {
        command = parseLocal(input, memory: memory);
      }
    }
    if (command.intent == AssistantIntent.shopping &&
        _missingIngredients.hasMatch(command.item)) {
      command = const AssistantCommand(
        intent: AssistantIntent.clarify,
        question: '어느 요리의 부족한 재료를 장보기에 담을까요?',
      );
    }
    if (command.intent == AssistantIntent.recommend &&
        !command.suppliedFields.contains('batchIds') &&
        command.batchIds.isEmpty) {
      final grounded = _explicitRecommendationBatches(input, command);
      if (grounded.isNotEmpty) {
        command = AssistantCommand.fromJson({
          for (final entry in command.toJson().entries)
            if (command.suppliedFields.contains(entry.key))
              entry.key: entry.value,
          'intent': command.intent.name,
          'batchIds': grounded,
        });
      }
    }
    final refersToLast =
        RegExp(r'^(그거|그걸|그것|이거|이걸|그 재료)').hasMatch(input.trim()) &&
        memory.lastBatchId != null;
    if (refersToLast &&
        command.changesInventory &&
        command.intent != AssistantIntent.create) {
      command = command.withTarget(memory.lastBatchId!);
    }
    if (command.intent == AssistantIntent.create) {
      final location =
          _mentionedStorage(input) ??
          pendingReply?.storage ??
          await preferredStorage();
      command = AssistantCommand.fromJson({
        ...command.toJson(),
        'storage': location.name,
      });
    } else if (useAi &&
        pendingReply == null &&
        !refersToLast &&
        (command.changesInventory ||
            command.intent == AssistantIntent.search)) {
      command = _groundInventoryTarget(command, input);
    }
    if (_disposed || initialContext != requestContext) {
      throw StateError('재고 또는 조리 상태가 변경되어 이전 요청을 중단했어요.');
    }
    if (command.intent == AssistantIntent.clarify) {
      // Keep the action that elicited a quantity question, not the clarify intent.
      final incomplete = parseLocal(input, memory: memory);
      if (incomplete.changesInventory) memory.pending = incomplete;
    } else if (pendingReply == null && !command.changesInventory) {
      memory.pending = null;
    }
    memory.remember('user', input);
    return command;
  }

  List<String> _explicitRecommendationBatches(
    String input,
    AssistantCommand command,
  ) {
    String normalize(String value) => value.replaceAll('계란', '달걀');
    final text = normalize(input);
    final excluded = command.excludedIngredients.map(normalize).toSet();
    final usable = store.activeBatches.where((b) => b.isAvailableForUse);
    return usable
        .where((batch) {
          final name = normalize(batch.name).trim();
          if (name.isEmpty || excluded.contains(name)) return false;
          final boundary = name.length == 1
              ? r'(?=으로|로|이랑|랑|하고|와|과|\s*(?:넣고|넣어|써서|사용|활용|재료))'
              : r'(?=[\s,]|은|는|을|를|이|가|와|과|로|으로|이랑|랑|하고|이나|나|도|만|$)';
          final mentions = RegExp(
            '(^|[\\s,])${RegExp.escape(name)}$boundary',
          ).allMatches(text);
          return mentions.any((mention) {
            final rest = text.substring(mention.end);
            if (RegExp(
              r'^\s*(?:은|는|을|를|이|가)?\s*(?:없이|빼|제외|말고|알레르기|안\s*(?:들어가|쓰|넣)|싫어|못\s*먹)',
            ).hasMatch(rest)) {
              return false;
            }
            // Conjunction negation: "김치랑 두부 말고 다른 요리"
            if (RegExp(
              r'^(?:이랑|랑|와|과|하고)\s*[가-힣a-zA-Z0-9\s]{1,12}?(?:은|는|을|를)?\s*(?:없이|빼고|제외|말고)',
            ).hasMatch(rest)) {
              return false;
            }
            return true;
          });
        })
        .map((batch) => batch.id)
        .toList();
  }

  AssistantCommand? _pendingReply(String raw) {
    final pending = memory.pending;
    if (pending == null || !pending.changesInventory) return null;
    final text = raw.trim().replaceAll(RegExp(r'[.!?]+$'), '');
    final amountText = text.replaceFirst(RegExp(r'^아니(?:야)?[,，]?\s*'), '');
    final amount = RegExp(
      r'^(\d+(?:\.\d+)?)\s*(kg|ml|g|L|개|팩|봉|병|캔)(?:이야|요|만|으로)?$',
    ).firstMatch(amountText);
    if (amount != null) {
      return AssistantCommand.fromJson({
        ...pending.toJson(),
        'quantity': double.parse(amount.group(1)!),
        'unit': amount.group(2),
      });
    }
    final locationReply = RegExp(
      r'^(냉장|냉동|실온)(?:실|고)?(?:에\s*있는\s*(?:거|것)|\s*(?:거|것))$',
    ).firstMatch(text);
    if (locationReply != null && pending.intent != AssistantIntent.create) {
      final targetStorage = switch (locationReply.group(1)) {
        '냉동' => StorageType.freezer,
        '실온' => StorageType.pantry,
        _ => StorageType.fridge,
      };
      final matches = store.activeBatches
          .where(
            (b) =>
                ingredientKey(b.name) == ingredientKey(pending.item) &&
                b.storageType == targetStorage,
          )
          .toList();
      if (matches.length == 1) return pending.withTarget(matches.single.id);
    }
    final ordinal = RegExp(r'^(첫\s*번째|두\s*번째|세\s*번째|[1-9]\s*번)(?:\s*(?:거|것))?$')
        .firstMatch(text);
    if (ordinal != null) {
      final token = ordinal.group(1)!;
      final index = token.startsWith('첫')
          ? 0
          : token.startsWith('두')
          ? 1
          : token.startsWith('세')
          ? 2
          : int.parse(token[0]) - 1;
      final candidates = memory.resultBatchIds
          .where(
            (id) => store.activeBatches.any(
              (b) =>
                  b.id == id &&
                  ingredientKey(b.name) == ingredientKey(pending.item),
            ),
          )
          .toList();
      if (index < candidates.length) {
        return pending.withTarget(candidates[index]);
      }
    }
    final location = switch (text) {
      '냉장' || '냉장고' || '냉장실' || '냉장실로' => StorageType.fridge,
      '냉동' || '냉동고' || '냉동실' || '냉동실로' => StorageType.freezer,
      '실온' || '팬트리' || '실온으로' => StorageType.pantry,
      _ => null,
    };
    if (location != null && pending.intent == AssistantIntent.move) {
      return AssistantCommand.fromJson({
        ...pending.toJson(),
        'storage': location.name,
      });
    }
    return null;
  }

  List<Map<String, dynamic>> inventoryContext() => store.activeBatches
      .map(
        (b) => {
          'id': b.id,
          'revision': b.revision,
          'name': b.name,
          'storage': b.storageType.name,
          'quantity': b.quantityMode == QuantityMode.measured
              ? b.quantity
              : null,
          'unit': b.unit,
          'quantityMode': b.quantityMode.name,
          'stockLevel': b.stockLevel.name,
          'expiryDate': b.expiryDate?.toIso8601String(),
          'expiryStatus': b.expiryStatus.name,
          'daysRemaining': b.daysRemaining(),
          'openedStatus': b.openedStatus.name,
          'createdAt': b.createdAt.toIso8601String(),
        },
      )
      .toList();

  // The full local snapshot detects stale responses. Only scoped rows enter a prompt.
  Map<String, dynamic> _promptInventory(
    String input, {
    Recipe? recipe,
    AssistantCommand? parsed,
    bool forAnswer = false,
  }) {
    final active = store.activeBatches;
    final query = ingredientKey(input);
    final local = parsed ?? parseLocal(input, memory: memory);
    if (!forAnswer && local.intent == AssistantIntent.create) {
      return {'rows': [], 'partial': active.isNotEmpty};
    }
    final item = ingredientKey(local.item);
    final hasItem =
        item.isNotEmpty &&
        (local.changesInventory || local.intent == AssistantIntent.search);
    final recipeNames =
        recipe?.ingredients.map((i) => ingredientKey(i.name)).toSet() ?? {};
    final refersBack = RegExp(r'그거|그걸|이거|그 재료|그것|그 묶음').hasMatch(input);
    final mentioned = active.where((b) {
      final name = ingredientKey(b.name);
      return query.contains(name) ||
          (hasItem && name.contains(item)) ||
          (refersBack && b.id == memory.lastBatchId) ||
          recipeNames.contains(name);
    }).toList();
    final suggestsFromStock = RegExp(r'있는\s*걸로|있는\s*재료|뭘\s*먹|대신|대체')
        .hasMatch(input);
    final asksAboutInventory = RegExp(r'재고|보유|있는|남은|냉장|냉동|임박').hasMatch(input);
    final mentionedIds = mentioned.map((b) => b.id).toSet();
    final candidates = forAnswer && suggestsFromStock
        ? [...mentioned, ...active.where((b) => !mentionedIds.contains(b.id))]
        : mentioned.isNotEmpty || hasItem
        ? mentioned
        : forAnswer && asksAboutInventory
        ? active
        : const <InventoryBatch>[];
    final rows = candidates.map(
      (b) => {
        'id': b.id,
        'name': b.name,
        'storage': b.storageType.name,
        if (forAnswer) ...{
          if (b.quantityMode == QuantityMode.measured) ...{
            'quantity': b.quantity,
            'unit': b.unit,
          } else
            'stockLevel': b.stockLevel.name,
          'expiryStatus': b.expiryStatus.name,
          'daysRemaining': ?b.daysRemaining(),
        },
      },
    );
    final sent = _boundedItems(rows, 24000);
    return {'rows': sent, 'partial': sent.length < active.length};
  }

  static List<T> _boundedItems<T>(Iterable<T> values, int byteBudget) {
    final retained = <T>[];
    for (final value in values) {
      // The JSON is embedded as text in an outer JSON HTTP body.
      final size = utf8.encode(jsonEncode(jsonEncode(value))).length + 1;
      if (size > byteBudget) break;
      byteBudget -= size;
      retained.add(value);
    }
    return retained;
  }

  List<Map<String, String>> _recentTurns() =>
      _boundedItems(memory.turns.reversed.take(12), 16000).reversed.toList();

  Map<String, dynamic>? _commandContext(AssistantCommand? command) {
    if (command == null) return null;
    return {
      ...command.toJson(),
      'batchIds': _boundedItems(command.batchIds, 4096),
    };
  }

  bool _needsHistory(AssistantCommand local, String input) =>
      local.item.isEmpty ||
      !(local.changesInventory || local.intent == AssistantIntent.search) ||
      RegExp(r'그럼|그러면|그중|그거|그걸|그것|이거|이걸|그 재료|번째|번 거|대신|대체').hasMatch(input);

  Map<String, dynamic> _interpretationHistory(Recipe? recipe, int? recipeStep) {
    final session = store.cookingSession;
    final snapshot = session?['recipe'];
    if (recipe == null &&
        snapshot is Map &&
        !['ended', 'completed'].contains(session?['status'])) {
      try {
        recipe = Recipe.fromJson(Map<String, dynamic>.from(snapshot));
        recipeStep = (session?['step'] as num?)?.toInt();
      } on FormatException {
        // Other commands can still use conversational context without a valid saved recipe.
      }
    }
    return {
      '이전 추천 조건': ?_commandContext(memory.recommendation),
      '선택한 레시피명': ?memory.selectedRecipe?.title,
      if (memory.resultBatchIds.isNotEmpty)
        '최근 검색 결과 ID(순서대로)': _boundedItems(memory.resultBatchIds, 4096),
      '현재 요리 맥락': ?_recipeContext(recipe, recipeStep ?? 0),
      '이전 재료': ?memory.lastItem,
      '이전 묶음 ID': ?memory.lastBatchId,
      '확인 중 명령': ?_commandContext(memory.pending),
      if (memory.turns.isNotEmpty) '최근 대화': _recentTurns(),
      if (memory.recipes.isNotEmpty)
        '추천받은 레시피': [
          for (final (index, r) in memory.recipes.indexed)
            {'recipeIndex': index + 1, 'title': r.title},
        ],
    };
  }

  Map<String, dynamic>? _recipeContext(
    Recipe? recipe,
    int step, {
    bool includeSteps = false,
  }) {
    if (recipe == null) return null;
    return {
      'title': recipe.title,
      'step': step,
      if (recipe.steps.isNotEmpty)
        'currentStep': recipe.steps[step.clamp(0, recipe.steps.length - 1)],
      if (includeSteps) ...{
        'steps': _boundedItems(recipe.steps, 10000),
        'ingredients': _boundedItems(
          recipe.ingredients.map((i) => i.toJson()),
          10000,
        ),
        'allergens': recipe.allergens,
        'allergensKnown': recipe.allergensKnown,
      },
    };
  }

  String get requestContext => jsonEncode({
    'memoryRevision': memory.revision,
    'isDemo': store.isDemo,
    'inventory': inventoryContext(),
    'cooking': store.cookingSession,
  });

  /// Merge only explicitly supplied follow-up fields. Callers commit this to
  /// memory only after a recommendation succeeds.
  AssistantCommand recommendationConditions(
    AssistantCommand command, {
    String defaultPreferences = '',
    String defaultEquipment = '',
  }) {
    final previous = command.refineRecommendation
        ? memory.recommendation
        : null;
    final fields = command.suppliedFields;
    bool supplied(String key) => fields.contains(key);
    final usable = store.activeBatches
        .where((b) => b.isAvailableForUse)
        .toList();
    final ids = supplied('batchIds') || command.batchIds.isNotEmpty
        ? command.batchIds
        : command.item.isNotEmpty
        ? usable
              .where(
                (b) => ingredientKey(b.name) == ingredientKey(command.item),
              )
              .map((b) => b.id)
              .toList()
        : previous?.batchIds ?? <String>[];
    String extraPref = '';
    if (command.item.isNotEmpty && ids.isEmpty) {
      final hasExpiredOnly = store.activeBatches.any(
        (b) => ingredientKey(b.name) == ingredientKey(command.item),
      );
      if (hasExpiredOnly) {
        throw StateError('선택한 재료는 표시 기한이 지났어요. 재고의 날짜와 보관 상태를 확인해주세요.');
      }
      // If AI placed a requested dish/theme (e.g. "김치찌개") in `item`, treat it as a preference
      // when there is no matching batch unless explicit batchIds were requested.
      extraPref = command.item.trim();
    }
    if (ids.any((id) => !usable.any((b) => b.id == id))) {
      throw StateError('추천 재료의 재고가 변경됐거나 표시 기한이 지났어요. 재료를 다시 선택해주세요.');
    }
    final basePreferences =
        supplied('preferences') || command.preferences.isNotEmpty
        ? command.preferences
        : previous?.preferences ?? defaultPreferences;
    final mergedPreferences = extraPref.isEmpty
        ? basePreferences
        : basePreferences.isEmpty
        ? extraPref
        : '$basePreferences, $extraPref';
    return AssistantCommand(
      intent: AssistantIntent.recommend,
      batchIds: ids,
      excludedIngredients:
          supplied('excludedIngredients') ||
              command.excludedIngredients.isNotEmpty
          ? command.excludedIngredients
          : previous?.excludedIngredients ?? const [],
      servings: supplied('servings') || command.servings != 1
          ? command.servings
          : previous?.servings ?? 1,
      maxMinutes: supplied('maxMinutes') || command.maxMinutes != 30
          ? command.maxMinutes
          : previous?.maxMinutes ?? 30,
      preferences: mergedPreferences,
      equipment: supplied('equipment') || command.equipment.isNotEmpty
          ? command.equipment
          : previous?.equipment ?? defaultEquipment,
    );
  }

  static int? recipeChoiceNumber(String text) {
    final choice = RegExp(
      r'^(?:추천\s*)?(\d+)(?:\s*번(?:째)?)?(?:\s*(?:요리|레시피|메뉴|것|거))?(?:\s*선택(?:해\s*줘)?)?$',
    ).firstMatch(text.trim());
    if (choice != null) return int.tryParse(choice.group(1)!);
    return switch (text.replaceAll(RegExp(r'\s'), '')) {
      '첫번째' || '첫번째요리' || '첫번째메뉴' || '첫번째레시피' || '첫번째거' || '첫번째것' => 1,
      '두번째' || '두번째요리' || '두번째메뉴' || '두번째레시피' || '두번째거' || '두번째것' => 2,
      '세번째' || '세번째요리' || '세번째메뉴' || '세번째레시피' || '세번째거' || '세번째것' => 3,
      _ => null,
    };
  }

  static AssistantCommand? _recipeShoppingCommand(String raw) {
    final text = raw.trim().replaceFirst(RegExp(r'[.!?]+$'), '');
    final hasDestination = _shoppingDestination.hasMatch(text);
    final request = text
        .replaceAll(RegExp(r'(?:장바구니|장보기(?:\s*목록)?)(?:에다가|에|으로|로)?'), '')
        .trim();
    final missing = _missingIngredients.firstMatch(request);
    if (missing == null) return null;
    final action = RegExp(
      r'(담아|담기|넣어|넣기|보내기?|추가(?:해|하기)?)(?:\s*(?:줘요?|주세요|주라|줄래요?))?$',
    ).firstMatch(request);
    if (action == null || (!hasDestination && !action[1]!.startsWith('담'))) {
      if (!hasDestination ||
          RegExp(r'뭐야|뭐가|무엇|알려|있어|있나|필요해').hasMatch(text)) {
        return null;
      }
      return const AssistantCommand(
        intent: AssistantIntent.clarify,
        question:
            '레시피의 부족한 재료를 보려면 요리를 선택해주세요. 장보기에 담으려면 “없는 재료 담아줘”라고 말씀해주세요.',
      );
    }
    if (action.start < missing.end ||
        !RegExp(
          r'^(?:들)?(?:을|를|만|도|는)?\s*(?:좀|바로|지금|같이|한\s*번)?\s*(?:모두|전부|다|한꺼번에|한번에)?\s*(?:좀|바로|지금)?$',
        ).hasMatch(request.substring(missing.end, action.start).trim())) {
      return const AssistantCommand(
        intent: AssistantIntent.clarify,
        question: '어느 요리의 부족한 재료를 담을까요? 개별 품목은 재료 이름으로 알려주세요.',
      );
    }
    final target = request
        .substring(0, missing.start)
        .trim()
        .replaceFirst(RegExp(r'\s*(?:메뉴|레시피|요리)?\s*(?:에서|의|에)?$'), '')
        .trim();
    final selected = RegExp(
      r'^(?:이|그|해당|현재|지금|방금|선택한|고른|추천한|방금\s*(?:선택한|고른|추천한|추천받은)|아까\s*(?:선택한|고른|추천한)|냉장고|우리\s*집)?$',
    ).hasMatch(target);
    final index = recipeChoiceNumber(target);
    return AssistantCommand(
      intent: AssistantIntent.recipeShopping,
      recipeIndex: index,
      item: selected || index != null ? '' : target,
    );
  }

  static StorageType? _mentionedStorage(String text, {bool destination = false}) {
    if (destination) {
      final destMatch = RegExp(
        r'(냉장|냉동|실온|상온|팬트리|fridge|freezer|pantry)(?:실|고|칸)?(?:으로|로|에)(?:\s|$)',
        caseSensitive: false,
      ).allMatches(text).lastOrNull;
      if (destMatch != null) {
        return _mentionedStorage(destMatch.group(1)!);
      }
    }
    if (RegExp(r'냉동|freezer', caseSensitive: false).hasMatch(text)) {
      return StorageType.freezer;
    }
    if (RegExp(r'실온|상온|팬트리|pantry', caseSensitive: false).hasMatch(text)) {
      return StorageType.pantry;
    }
    if (RegExp(r'냉장|fridge', caseSensitive: false).hasMatch(text)) {
      return StorageType.fridge;
    }
    return null;
  }

  static const Set<String> _protectedKoreanNouns = {
    '오이',
    '냉이',
    '떡볶이',
    '양송이',
    '새송이',
    '팽이',
    '골뱅이',
    '알로에',
    '브로콜리',
    '셀러리',
    '파슬리',
    '블루베리',
    '스트로베리',
    '체리',
    '키위',
    '오렌지',
    '소시지',
    '김치',
    '멸치',
    '참치',
    '꽁치',
    '갈치',
    '가지',
    '돼지',
    '소고기',
    '돼지고기',
    '닭고기',
    '계란말이',
    '김말이',
    '북어채',
    '진미채',
    '도라지',
    '고사리',
    '미나리',
    '꽈리고추',
    '애호박',
    '단호박',
    '요거트',
    '치즈',
    '버터',
    '카레',
    '순대',
    '만두',
    '두부',
    '연두부',
    '순두부',
    '유부',
    '다시마',
    '미역',
    '파스타',
    '토마토',
    '아보카도',
    '포도',
    '자두',
    '망고',
    '레몬',
    '라임',
    '사과',
    '배',
    '감자',
    '고구마',
    '양파',
    '대파',
    '쪽파',
    '부추',
    '배추',
    '상추',
    '깻잎',
    '시금치',
    '무',
    '당근',
    '피망',
    '파프리카',
    '고추',
    '마늘',
    '생강',
  };

  static AssistantCommand parseLocal(String raw, {AssistantMemory? memory}) {
    final recipeShopping = _recipeShoppingCommand(raw);
    if (recipeShopping != null) return recipeShopping;
    var s = raw.trim().replaceAll(RegExp(r'[.!?]+$'), '');
    for (final e in const {
      '한 개': '1개',
      '한개': '1개',
      '두 개': '2개',
      '두개': '2개',
      '세 개': '3개',
      '세개': '3개',
      '네 개': '4개',
      '네개': '4개',
      '한 팩': '1팩',
      '한팩': '1팩',
      '두 팩': '2팩',
      '두팩': '2팩',
      '세 팩': '3팩',
      '네 팩': '4팩',
      '한 봉': '1봉',
      '두 봉': '2봉',
      '한 병': '1병',
      '두 병': '2병',
      '한 캔': '1캔',
      '두 캔': '2캔',
      '밀리리터': 'ml',
      '리터': 'L',
      '킬로그램': 'kg',
      '그램': 'g',
    }.entries) {
      s = s.replaceAll(e.key, e.value);
    }
    final isRecommendationQuery = RegExp(r'추천|만들\s*수|뭐\s*(먹|만들)').hasMatch(s);
    if (!isRecommendationQuery && RegExp(r'하나|둘|셋').hasMatch(s)) {
      return const AssistantCommand(
        intent: AssistantIntent.clarify,
        question: '수량과 단위를 구체적으로 알려주세요. 예: 우유 1팩 추가',
      );
    }
    final pronoun = RegExp(r'^(그거|그걸|그것|이거|이걸|그 재료)');
    if (pronoun.hasMatch(s)) {
      if (memory?.lastItem == null) {
        return const AssistantCommand(
          intent: AssistantIntent.clarify,
          question: '어떤 재료를 말하나요? 재료 이름을 알려주세요.',
        );
      }
      s = s.replaceFirst(pronoun, memory!.lastItem!);
    }
    if (RegExp(r'다음\s*단계').hasMatch(s)) {
      return const AssistantCommand(intent: AssistantIntent.cookingNext);
    }
    if (RegExp(r'이전\s*단계').hasMatch(s)) {
      return const AssistantCommand(intent: AssistantIntent.cookingPrevious);
    }
    if (RegExp(r'다시\s*읽|읽어\s*줘').hasMatch(s)) {
      return const AssistantCommand(intent: AssistantIntent.cookingRead);
    }
    if (RegExp(r'일시\s*정지|잠깐\s*멈').hasMatch(s)) {
      return const AssistantCommand(intent: AssistantIntent.cookingPause);
    }
    if (RegExp(r'계속\s*(하기|해|요리)|조리\s*재개').hasMatch(s)) {
      return const AssistantCommand(intent: AssistantIntent.cookingResume);
    }
    if (RegExp(r'요리\s*완료|조리\s*완료|다\s*만들').hasMatch(s)) {
      return const AssistantCommand(intent: AssistantIntent.cookingFinish);
    }
    final choice = RegExp(r'(\d+)\s*(번|번째).*(선택|시작|요리)').firstMatch(s);
    if (choice != null) {
      final parsedIdx = int.tryParse(choice.group(1)!);
      if (parsedIdx != null && parsedIdx >= 1 && parsedIdx <= 10) {
        return AssistantCommand.fromJson({
          'intent': s.contains('시작') ? 'cookingStart' : 'selectRecipe',
          'recipeIndex': parsedIdx,
        });
      }
    }
    if (RegExp(r'^(요리|조리)\s*시작(해|해줘|하기)?$').hasMatch(s)) {
      return const AssistantCommand(intent: AssistantIntent.cookingStart);
    }
    if (RegExp(r'어떻게\s*버|분리\s*배출|보관\s*(법|방법)|처리\s*방법').hasMatch(s)) {
      return AssistantCommand(
        intent: AssistantIntent.guide,
        item: s.replaceAll(RegExp(r'어떻게.*|분리\s*배출.*|보관.*|처리.*'), '').trim(),
      );
    }
    final storage = _mentionedStorage(s);
    String clean(String t) {
      var v = t
          .replaceAll(
            RegExp(r'냉장실|냉동실|냉장고|냉동고|냉장\s*칸|냉동\s*칸|냉장|냉동|실온|상온|팬트리'),
            '',
          )
          .replaceAll(RegExp(r'^(에|에서|으로|로)\s*'), '')
          .trim();
      if (_protectedKoreanNouns.contains(v) || v.length <= 1) return v;
      // Only strip case particles when the word is not a known/protected noun;
      // enforce Hangul final-consonant (받침) rules for 이/가/은/는/을/를/으로/로.
      final particle = RegExp(r'(으로|을|를|은|는|이|가|로|에)$').firstMatch(v);
      if (particle != null) {
        final stem = v.substring(0, particle.start);
        final suffix = particle.group(1)!;
        if (stem.isNotEmpty) {
          final lastCode = stem.codeUnitAt(stem.length - 1);
          final isHangul = lastCode >= 0xAC00 && lastCode <= 0xD7A3;
          final hasBatchim = isHangul && ((lastCode - 0xAC00) % 28) != 0;
          final validParticle = switch (suffix) {
            '을' || '은' || '이' || '으로' => !isHangul || hasBatchim,
            '를' || '는' || '가' => !isHangul || !hasBatchim,
            '로' => !isHangul || !hasBatchim || ((lastCode - 0xAC00) % 28) == 8,
            '에' => stem.length >= 2,
            _ => false,
          };
          if (validParticle &&
              !(suffix == '이' && stem.length <= 2 && _protectedKoreanNouns.contains(v))) {
            v = stem.trim();
          }
        }
      }
      return v;
    }

    final shoppingDestination = _shoppingDestination.firstMatch(s);
    if (shoppingDestination != null) {
      final beforeDest = s.substring(0, shoppingDestination.start).trim();
      final afterDest = s
          .substring(shoppingDestination.end)
          .replaceFirst(RegExp(r'^(?:에다가|에|으로|로)?\s*'), '')
          .replaceFirst(
            RegExp(r'\s*(?:담아|담기|넣어|넣기|추가)(?:해\s*줘요?|해\s*주세요|해\s*줘|줘요?|주세요|해)?$'),
            '',
          )
          .trim();
      final name = clean(beforeDest.isNotEmpty ? beforeDest : afterDest);
      final m = RegExp(r'^(.+?)\s*(\d+(?:\.\d+)?)\s*(kg|ml|g|L|개|팩|봉|병|캔)$')
          .firstMatch(name);
      return AssistantCommand(
        intent: AssistantIntent.shopping,
        item: m == null ? name : clean(m.group(1)!),
        quantity: m == null ? null : double.parse(m.group(2)!),
        unit: m?.group(3),
      );
    }
    if (RegExp(r'옮|이동').hasMatch(s)) {
      final destStorage = _mentionedStorage(s, destination: true);
      final cleanedItem = clean(
        s
            .replaceAll(RegExp(r'(?:냉장|냉동|실온|상온|팬트리)(?:실|고|칸)?(?:에\s*있는|에서|으로|로|에)?'), '')
            .replaceAll(RegExp(r'(?:옮겨|옮기|이동).*$'), ''),
      );
      return AssistantCommand(
        intent: AssistantIntent.move,
        item: cleanedItem,
        storage: destStorage ?? storage,
      );
    }
    final qty = RegExp(
      r'^(.+?)\s*(\d+(?:\.\d+)?)\s*(kg|ml|g|L|개|팩|봉|병|캔)\s*(.*)$',
    ).firstMatch(s);
    if (qty != null) {
      final suffix = qty.group(4)!;
      final intent = RegExp(r'먹|사용|소비|차감|썼|쓰').hasMatch(suffix)
          ? AssistantIntent.consume
          : RegExp(r'버|폐기').hasMatch(suffix)
          ? AssistantIntent.discard
          : RegExp(r'수정|변경|맞춰').hasMatch(suffix)
          ? AssistantIntent.update
          : RegExp(r'추가|등록|넣어').hasMatch(suffix)
          ? AssistantIntent.create
          : null;
      if (intent != null) {
        return AssistantCommand.fromJson({
          'intent': intent.name,
          'item': clean(qty.group(1)!),
          'quantity': double.parse(qty.group(2)!),
          'unit': qty.group(3),
          if (storage != null) 'storage': storage.name,
        });
      }
    }
    if (isRecommendationQuery ||
        (memory?.recommendation != null &&
            RegExp(
              r'다시|바꿔|말고|줄여|늘려|인분|분\s*(안|이내|으로)|맵지|안\s*맵|전자레인지|에어프라이어|빼고|없이',
            ).hasMatch(s))) {
      final minutes = RegExp(r'(\d+)\s*분').firstMatch(s);
      final servings = RegExp(r'(\d+)\s*인분').firstMatch(s);
      final parsedMinutes = minutes == null ? null : int.tryParse(minutes.group(1)!);
      final parsedServings = servings == null ? null : int.tryParse(servings.group(1)!);
      final refining =
          memory?.recommendation != null &&
          RegExp(r'다시|바꿔|말고|줄여|늘려|인분|분\s*(안|이내|으로)|맵지|안\s*맵|전자레인지|에어프라이어|빼고|없이')
              .hasMatch(s);
      final preference = RegExp(r'맵지|안\s*맵|덜\s*맵|채식|담백|저염|달지|알레르기|제외|빼고|없이')
          .hasMatch(s);
      final equipment = RegExp(r'전자레인지|에어프라이어|오븐|가스레인지|인덕션')
          .allMatches(s)
          .map((m) => m.group(0)!)
          .join(', ');
      final exclusions = RegExp(r'([가-힣a-zA-Z]+?)\s*(?:없이|빼고|제외)')
          .allMatches(s)
          .map((m) => m.group(1)!.replaceFirst(RegExp(r'(은|는|을|를)$'), ''))
          .where((name) => name.isNotEmpty)
          .toList();
      final combinedPref = refining && memory!.recommendation!.preferences.isNotEmpty
          ? '${memory.recommendation!.preferences}; 다음 요청을 우선 적용: $s'
          : s;
      final cappedPref = combinedPref.length > 480
          ? combinedPref.substring(combinedPref.length - 480)
          : combinedPref;
      return AssistantCommand.fromJson({
        'intent': 'recommend',
        if (RegExp(r'그걸로|그거로|그 재료').hasMatch(raw) &&
            memory?.lastBatchId != null)
          'batchIds': [memory!.lastBatchId!],
        if (RegExp(r'그걸로|그거로|그 재료').hasMatch(raw))
          'item': memory?.lastItem ?? '',
        if (parsedMinutes != null && parsedMinutes >= 1 && parsedMinutes <= 600)
          'maxMinutes': parsedMinutes,
        if (parsedServings != null && parsedServings >= 1 && parsedServings <= 20)
          'servings': parsedServings,
        if (preference) 'preferences': cappedPref,
        if (equipment.isNotEmpty) 'equipment': equipment,
        if (exclusions.isNotEmpty)
          'excludedIngredients': {
            if (refining) ...memory!.recommendation!.excludedIngredients,
            ...exclusions,
          }.toList(),
        'refineRecommendation': refining,
      });
    }
    if (RegExp(r'임박|이번\s*주|먼저\s*먹|소비기한').hasMatch(s) &&
        !RegExp(r'버렸|폐기|버려').hasMatch(s)) {
      return const AssistantCommand(intent: AssistantIntent.expiring);
    }
    final vagueUse = RegExp(
      r'^(.+?)\s*(?:조금|약간|적당히)?\s*(썼어요?|사용했어요?|먹었어요?|버렸어요?)$',
    ).firstMatch(s);
    if (vagueUse != null) {
      return AssistantCommand(
        intent: vagueUse.group(2)!.startsWith('버렸')
            ? AssistantIntent.discard
            : AssistantIntent.consume,
        item: clean(vagueUse.group(1)!),
      );
    }
    final incomplete = RegExp(
      r'^(.+?)\s*(추가|등록|사용|소비|폐기|수정)(?:해\s*줘요?|해\s*주세요|해\s*줘)?$',
    ).firstMatch(s);
    if (incomplete != null) {
      return AssistantCommand(
        intent: switch (incomplete.group(2)) {
          '추가' || '등록' => AssistantIntent.create,
          '사용' || '소비' => AssistantIntent.consume,
          '폐기' => AssistantIntent.discard,
          _ => AssistantIntent.update,
        },
        item: clean(incomplete.group(1)!),
      );
    }
    if (RegExp(r'있어|있나|있니|있나요|있을까|몇\s*개|얼마나\s*남|찾아|조회').hasMatch(s)) {
      final item = clean(
        s.replaceAll(RegExp(r'몇\s*개.*|얼마나\s*남.*|있(?:어|나|니|나요|을까).*|찾아.*|조회.*'), ''),
      );
      return AssistantCommand(
        intent: AssistantIntent.search,
        item: item,
        storage: storage,
      );
    }
    if (RegExp(r'얼마나\s*넣|너무\s*(짜|짠)|어떻게|대신').hasMatch(s)) {
      return AssistantCommand(intent: AssistantIntent.coach, question: raw);
    }
    return const AssistantCommand(
      intent: AssistantIntent.clarify,
      question: '현재 로컬 명령은 “두부 있어?”, “두부 100g 사용”, “우유 1팩 추가”, “대파 냉동실로 이동”, “우유 장보기 추가”처럼 입력해주세요. 자연어 AI 해석은 API 연결 후 사용할 수 있어요.',
    );
  }

  List<InventoryBatch> search(AssistantCommand c) {
    final result = store.activeBatches
        .where(
          (b) =>
              (c.batchId == null || b.id == c.batchId) &&
              (c.item.isEmpty ||
                  ingredientKey(b.name).contains(ingredientKey(c.item))) &&
              (c.storage == null || b.storageType == c.storage),
        )
        .toList();
    memory.resultBatchIds = result.map((b) => b.id).toList();
    if (result.length == 1) {
      selectBatch(result.single.id);
    } else {
      memory.lastItem = c.item.isEmpty ? null : c.item;
      memory.lastBatchId = null;
    }
    return result;
  }

  List<InventoryBatch> expiring(int days) {
    final result = store.activeBatches.where((b) {
      final n = b.daysRemaining();
      return n != null && n <= days;
    }).toList()..sort(compareBatchExpiry);
    memory.resultBatchIds = result.map((b) => b.id).toList();
    if (result.length == 1) {
      selectBatch(result.single.id);
    } else {
      memory.lastItem = null;
      memory.lastBatchId = null;
    }
    return result;
  }

  AssistantCommand _groundInventoryTarget(
    AssistantCommand command,
    String input,
  ) {
    final fields = command.toJson();
    if (command.intent != AssistantIntent.move) {
      final storage = _mentionedStorage(input);
      if (storage == null) {
        fields.remove('storage');
      } else {
        fields['storage'] = storage.name;
      }
    }
    if (command.batchId != null) {
      final identified = store.activeBatches
          .where((b) => b.id == command.batchId)
          .firstOrNull;
      if (command.item.isEmpty) {
        final localItem = parseLocal(input, memory: memory).item;
        fields['item'] = localItem.isNotEmpty
            ? localItem
            : identified?.name ?? '';
        if (fields['item'] == '') {
          return const AssistantCommand(
            intent: AssistantIntent.clarify,
            question: '어떤 재료 묶음인지 확인해주세요.',
          );
        }
      }
      final matches = _matchingBatches(AssistantCommand.fromJson(fields));
      final hasDisambiguator = RegExp(
        r'첫\s*번째|두\s*번째|세\s*번째|[1-9]\s*번|냉장|냉동|실온|팬트리|임박|먼저|오래된|최근|그거|그걸|이거|아까',
      ).hasMatch(input);
      final validDisambiguated =
          hasDisambiguator && matches.any((b) => b.id == command.batchId);
      if (!validDisambiguated &&
          (matches.length != 1 || matches.single.id != command.batchId)) {
        fields.remove('batchId');
      }
    }
    return AssistantCommand.fromJson(fields);
  }

  List<InventoryBatch> _matchingBatches(AssistantCommand command) => store
      .activeBatches
      .where(
        (batch) =>
            ingredientKey(batch.name) == ingredientKey(command.item) &&
            (command.intent == AssistantIntent.move ||
                command.storage == null ||
                batch.storageType == command.storage),
      )
      .toList();

  PreparedAssistantAction prepare(AssistantCommand c, String original) {
    c = AssistantCommand.fromJson(c.toJson());
    final id = nextId();
    PreparedAssistantAction draft({
      InventoryBatch? before,
      InventoryBatch? after,
      String? question,
      List<InventoryBatch> candidates = const [],
    }) {
      memory.pending = c.changesInventory ? c : memory.pending;
      if (candidates.isNotEmpty) {
        memory.resultBatchIds = candidates.map((b) => b.id).toList();
      }
      return PreparedAssistantAction(
        command: c,
        requestId: id,
        isDemo: store.isDemo,
        memoryRevision: memory.revision,
        originalText: original,
        before: before,
        after: after,
        clarification: question,
        candidates: candidates,
      );
    }

    if (c.intent == AssistantIntent.clarify) return draft(question: c.question);
    if (c.item.trim().isEmpty && c.batchId == null) {
      return draft(question: '어떤 재료인가요? 이름을 알려주세요.');
    }
    if (c.intent == AssistantIntent.create) {
      if (c.quantity == null || c.quantity! <= 0 || c.unit == null) {
        return draft(question: '추가할 수량과 단위를 알려주세요. 예: 두부 1개 추가');
      }
      return draft(
        after: InventoryBatch(
          id: 'batch-$id',
          name: c.item,
          quantity: c.quantity!,
          unit: c.unit!,
          storageType: c.storage ?? StorageType.fridge,
          expiryStatus: ExpiryStatus.unknown,
        ),
      );
    }
    final candidates = c.batchId == null
        ? _matchingBatches(c)
        : store.activeBatches.where((b) => b.id == c.batchId).toList();
    if (candidates.isEmpty) {
      return draft(question: '해당 재고 묶음을 찾지 못했어요. 이름 또는 보관함을 확인해주세요.');
    }
    if (candidates.length > 1) {
      return draft(
        question: '같은 재료가 여러 묶음에 있어요. 사용할 묶음을 선택해주세요.',
        candidates: candidates,
      );
    }
    final b = candidates.single;
    selectBatch(b.id);
    if (c.intent == AssistantIntent.move) {
      if (c.storage == null) return draft(question: '이동할 보관 위치를 알려주세요.');
      if (b.storageType == c.storage) {
        return draft(
          question: '${b.name}은(는) 이미 ${b.storageType.label}에 보관 중이에요.',
        );
      }
      return draft(
        before: b,
        after: b.copyWith(storageType: c.storage, shelfId: null, slotId: null),
      );
    }
    if (c.quantity == null || c.unit == null) {
      return draft(question: '수량과 단위를 알려주세요. 예: ${b.name} 1${b.unit} 사용');
    }
    if (b.quantityMode != QuantityMode.measured) {
      return draft(question: '상태형 재료는 상세 화면에서 충분·부족·없음으로 수정해주세요.');
    }
    double amount;
    try {
      amount = convertQuantity(c.quantity!, c.unit!, b.unit);
    } catch (_) {
      return draft(
        question: '${c.unit}를 ${b.unit}로 환산할 정보가 없어요. ${b.unit} 단위로 직접 알려주세요.',
      );
    }
    if (c.intent != AssistantIntent.update && amount <= 0) {
      return draft(question: '사용 또는 폐기 수량은 0보다 커야 해요.');
    }
    final after = c.intent == AssistantIntent.update
        ? amount
        : remainingQuantity(b.quantity, amount);
    if (after < 0) {
      return draft(question: '보유량 ${b.quantityLabel}보다 많아요. 사용량을 다시 확인해주세요.');
    }
    return draft(
      before: b,
      after: b.copyWith(quantity: after),
    );
  }

  Future<String> execute(
    PreparedAssistantAction p, {
    required bool approved,
  }) async {
    if (!p.canExecute) throw StateError('불명확한 명령은 실행할 수 없습니다.');
    if (p.needsApproval && !approved) throw StateError('확인 전에는 재고를 변경하지 않습니다.');
    if (p.isDemo != store.isDemo) throw StateError('보관함 모드가 바뀌었어요. 다시 확인해주세요.');
    if (p.memoryRevision != null && p.memoryRevision != memory.revision) {
      throw StateError('대화가 초기화되어 이전 제안은 실행할 수 없어요. 다시 요청해주세요.');
    }
    if (_executed.contains(p.requestId)) return '이미 반영한 요청입니다.';
    final c = p.command;
    if (p.before != null) {
      final now = store.batches.where((b) => b.id == p.before!.id).firstOrNull;
      if (now == null || now.revision != p.before!.revision) {
        throw StateError('재고가 변경되었어요. 최신 수량으로 다시 확인해주세요.');
      }
    }
    switch (c.intent) {
      case AssistantIntent.create:
        await store.add(p.after!, source: 'assistant', requestId: p.requestId);
      case AssistantIntent.update:
      case AssistantIntent.move:
        await store.update(
          p.after!,
          source: 'assistant',
          requestId: p.requestId,
        );
      case AssistantIntent.consume:
      case AssistantIntent.discard:
        await store.consume(
          p.before!.id,
          remainingQuantity(p.before!.quantity, p.after!.quantity),
          discard: c.intent == AssistantIntent.discard,
          source: 'assistant',
          requestId: p.requestId,
          expectedRevision: p.before!.revision,
        );
      default:
        throw StateError('실행할 수 없는 변경입니다.');
    }
    _executed.add(p.requestId);
    memory.pending = null;
    final b = store.batches.where((b) => b.id == p.after!.id).firstOrNull;
    if (b == null) throw StateError('저장 결과를 찾지 못했어요.');
    final message = c.intent == AssistantIntent.move
        ? '${b.name} → ${b.storageType.label} 이동 완료'
        : '${b.name} ${p.before?.quantityLabel ?? '신규'} → ${b.quantityLabel} 저장 완료';
    memory.remember('assistant', message);
    return message;
  }

  Future<String> coach(
    String question,
    Recipe recipe,
    int step, {
    List<String> allergies = const [],
    String preferences = '',
    String equipment = '',
  }) => converse(
    question,
    recipe: recipe,
    step: step,
    allergies: allergies,
    preferences: preferences,
    equipment: equipment,
  );

  Future<String> converse(
    String question, {
    Recipe? recipe,
    int step = 0,
    List<String> allergies = const [],
    String preferences = '',
    String equipment = '',
  }) async {
    memory.syncMode(store.isDemo);
    final initialContext = requestContext;
    final local = parseLocal(question, memory: memory);
    final needsHistory = _needsHistory(local, question);
    final hasExplicitRecipe = recipe != null;
    if (needsHistory) recipe ??= memory.selectedRecipe;
    if (!ai.isConfigured) {
      throw StateError(
        '복잡한 요리 질문은 제공 AI 연결이 필요해요. 현재 단계 읽기는 연결 없이 사용할 수 있습니다.',
      );
    }
    final activeSession = store.cookingSession;
    final isCooking =
        hasExplicitRecipe ||
        (activeSession != null &&
            !['ended', 'completed'].contains(activeSession['status']));
    final data = await ai.requestStructured(
      '''이전 대화와 현재 주방 상태를 이어받아 마지막 질문에 자연스러운 한국어로 답하세요. 일반 주방 질문도 답할 수 있습니다. 조리 중이 아니면 조리 중이라고 가정하지 마세요. 설명을 요청했는데 명령 예시만 반복하지 마세요. 확인되지 않은 수량이나 대상을 추측하지 말고 필요한 정보 하나만 질문하세요. 다음 행동을 한 가지 제안할 수 있지만 실제 실행한 것처럼 말하지 마세요. 임의 재고변경이나 외부영상 조회를 했다고 말하지 마세요. 식품 안전을 보장하거나 확인되지 않은 보관기한을 제시하지 마세요. 재료 정보가 부족하면 제품표시 확인을 안내하세요.
${isCooking ? '현재 조리 중인 레시피' : '참고 레시피(조리 중 아님)'}: ${jsonEncode(_recipeContext(recipe, step, includeSteps: true))}
현재 날짜: ${DateTime.now().toIso8601String()}
기한의 실제/추정/미상과 경과일을 구분하세요. 날짜만으로 먹어도 안전하다고 단정하지 마세요. 이번 추천 조건에 명시된 선호·도구가 저장된 기본 설정과 다르면 이번 조건을 우선하되 알레르기는 완화하지 마세요.
이전 추천 조건: ${jsonEncode(needsHistory ? _commandContext(memory.recommendation) : null)}
최근 대상: ${jsonEncode(needsHistory ? {'item': memory.lastItem, 'batchId': memory.lastBatchId} : null)}
현재 단계: ${isCooking && recipe != null ? step + 1 : '조리 중 아님'}
보유 재고: ${jsonEncode(_promptInventory(question, recipe: recipe, parsed: local, forAnswer: true))}
부분 목록인 경우 누락된 재료를 구매해야 한다고 단정하지 마세요.
피해야 할 알레르기: ${jsonEncode(allergies)}
사용자 선호: ${jsonEncode(preferences)}
사용 가능한 도구: ${jsonEncode(equipment)}
최근 대화: ${jsonEncode(needsHistory ? _recentTurns() : [])}
대체 재료를 제안할 때 위 알레르기를 적용하고 불명확한 성분은 안전하다고 단정하지 마세요.
질문: ${jsonEncode(question)}
JSON {"reply":"한국어 답변"}만 반환하세요.''',
    );
    final reply = data['reply'];
    if (reply is! String || reply.trim().isEmpty || reply.length > 5000) {
      throw const FormatException('요리 답변을 확인할 수 없어요.');
    }
    if (_disposed || initialContext != requestContext) {
      throw StateError('재고 또는 조리 상태가 변경되어 이전 답변을 중단했어요.');
    }
    memory.remember('assistant', reply);
    return reply;
  }
}
