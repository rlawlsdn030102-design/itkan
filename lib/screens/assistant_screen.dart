import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../design/app_theme.dart';
import '../design/kitchen_motion.dart';
import '../models/assistant_command.dart';
import '../models/inventory.dart';
import '../models/recipe.dart';
import '../models/shopping.dart';
import '../services/assistant_service.dart';
import '../services/ai_service.dart';
import '../services/cooking_preferences.dart';
import '../services/inventory_store.dart';
import '../services/shopping_store.dart';
import 'guide_screen.dart';
import 'intake_screen.dart';
import 'recipe_screen.dart';

class OpenShoppingListIntent extends Intent {
  const OpenShoppingListIntent();
}

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({
    super.key,
    required this.store,
    this.selectedBatchId,
    this.recipe,
    this.recipeStep,
    this.initialText,
    this.aiService,
  });
  final InventoryStore store;
  final String? selectedBatchId;
  final Recipe? recipe;
  final int? recipeStep;
  final String? initialText;
  final AiService? aiService;
  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantCard {
  _AssistantCard(
    this.text, {
    this.batches = const [],
    this.recipes = const [],
    this.proposal,
    this.plan,
    this.original = '',
    this.voice = false,
    this.lightCommand,
    this.shoppingRecipe,
    this.shoppingPreview,
    this.guideItem,
    this.cookingRecipe,
  });
  String text;
  final List<InventoryBatch> batches;
  final List<Recipe> recipes;
  final PreparedAssistantAction? proposal;
  final AssistantActionPlan? plan;
  late final List<bool> planStepEnabled = List<bool>.filled(
    plan?.steps.length ?? 0,
    true,
  );
  final AssistantCommand? lightCommand;
  final Recipe? shoppingRecipe;
  RecipeShoppingResult? shoppingPreview;
  bool get choosingShoppingRecipe =>
      lightCommand?.intent == AssistantIntent.recipeShopping &&
      recipes.isNotEmpty;
  final String original;
  final bool voice;
  final String? guideItem;
  final Recipe? cookingRecipe;
  bool closed = false;
  String? undoId;
  final List<String> planUndoIds = [];
  int? shoppingUndoRevision;
}

class _AssistantScreenState extends State<AssistantScreen> {
  late final service = AssistantService(
    store: widget.store,
    ai: widget.aiService,
  );
  late final shopping = ShoppingStore(inventory: widget.store);
  final input = TextEditingController();
  final inputFocus = FocusNode();
  final scroll = ScrollController();
  final speech = SpeechToText();
  final tts = FlutterTts();
  final cards = <_AssistantCard>[];
  bool busy = false,
      listening = false,
      _startingListen = false,
      voiceInput = false,
      readAloud = true,
      useAi = false;
  bool _lastCookingActive = false;
  static const _aiPreference = 'assistant_ai_interpretation_enabled';
  late final Future<void> _privacyReady;
  SharedPreferences? _preferences;
  bool _savingAiMode = false;
  AiConnectionStatus? _aiStatus;
  String? error;
  String? failedInput;
  bool failedVoice = false;
  String? requestContext;
  late int memoryRevision;
  String progress = '앞선 대화와 지금 주방을 함께 살펴보고 있어요…';
  void checkRequestContext() {
    if (!mounted || requestContext != service.requestContext) {
      throw StateError('재고 또는 조리 상태가 변경되어 이전 요청을 중단했어요. 현재 상태로 다시 시도해주세요.');
    }
  }

  Recipe? selectedRecipe;
  bool get hasActiveCookingSession {
    final session = widget.store.cookingSession;
    return session != null &&
        !['ended', 'completed'].contains(session['status']);
  }

  int get selectedRecipeStep =>
      selectedRecipe?.id == widget.recipe?.id ? widget.recipeStep ?? 0 : 0;
  @override
  void initState() {
    super.initState();
    selectedRecipe = widget.recipe ?? service.memory.selectedRecipe;
    if (widget.recipe != null) service.selectRecipe(widget.recipe!);
    input.text = widget.initialText ?? service.memory.draft;
    input.addListener(saveDraft);
    restoreConversation();
    _privacyReady = _loadAiMode();
    _aiStatus = service.ai.initialStatus;
    if (service.ai.isLoopbackProxy) {
      _loadAiStatus();
    }
    _lastCookingActive = hasActiveCookingSession;
    memoryRevision = service.memory.revision;
    widget.store.addListener(syncConversation);
    if (widget.selectedBatchId != null) {
      service.selectBatch(widget.selectedBatchId!);
    }
    shopping.initialize().catchError((e) {
      if (mounted) setState(() => error = '장보기 저장소를 열지 못했어요.');
    });
  }

  @override
  void dispose() {
    widget.store.removeListener(syncConversation);
    speech.cancel();
    tts.stop().catchError((_) => null);
    if (widget.aiService == null) {
      service.dispose();
    }
    shopping.dispose();
    input.dispose();
    inputFocus.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _loadAiMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _preferences = prefs;
        useAi =
            service.ai.isConfigured && (prefs.getBool(_aiPreference) ?? true);
      });
    } catch (_) {
      if (mounted) setState(() => error = '대화 설정을 읽지 못해 기기에서 명령을 해석해요.');
    }
  }

  Future<void> _loadAiStatus() async {
    try {
      final status = await service.ai.checkConnectionStatus();
      if (mounted) setState(() => _aiStatus = status);
    } catch (_) {
      // Non-blocking status check.
    }
  }

  void addCard(
    _AssistantCard card, {
    String? conversationText,
    bool remember = true,
  }) {
    if (!mounted) return;
    if (card.proposal != null ||
        card.lightCommand != null ||
        card.plan != null) {
      for (final previous in cards.where(
        (c) =>
            (c.proposal != null || c.lightCommand != null || c.plan != null) &&
            !c.closed,
      )) {
        previous.closed = true;
        previous.text = '${previous.text}\n이어진 요청으로 확인 내용을 갱신했어요.';
      }
    }
    if (remember) rememberReply(conversationText ?? card.text);
    setState(() => cards.add(card));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final maxExtent = scroll.position.maxScrollExtent;
      final target = card.plan != null && cards.length == 1
          ? (maxExtent - 220).clamp(0.0, maxExtent)
          : maxExtent;
      if (MediaQuery.disableAnimationsOf(context)) {
        scroll.jumpTo(target);
        return;
      }
      scroll
          .animateTo(
            target,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          )
          .whenComplete(() {
            if (mounted &&
                scroll.hasClients &&
                scroll.position.pixels > scroll.position.maxScrollExtent) {
              scroll.jumpTo(scroll.position.maxScrollExtent);
            }
          });
    });
  }

  void saveDraft() => service.memory.draft = input.text;

  void syncConversation() {
    service.memory.syncMode(widget.store.isDemo);
    if (!mounted) return;
    if (memoryRevision != service.memory.revision) {
      memoryRevision = service.memory.revision;
      _lastCookingActive = hasActiveCookingSession;
      setState(() {
        cards.clear();
        selectedRecipe = null;
        input.clear();
        error = null;
        failedInput = null;
      });
      return;
    }
    final cookingNow = hasActiveCookingSession;
    if (cookingNow != _lastCookingActive) {
      _lastCookingActive = cookingNow;
      setState(() {});
    }
  }

  void rememberReply(String text) {
    final last = service.memory.turns.lastOrNull;
    if (last?['role'] != 'assistant' || last?['text'] != text) {
      service.memory.remember('assistant', text);
    }
  }

  void restoreConversation() {
    String previousInput = '';
    for (final turn in service.memory.turns) {
      if (turn['role'] == 'user') {
        previousInput = turn['text'] ?? '';
      } else if (turn['role'] == 'assistant') {
        // Past proposals are text only: reopening never revives an approval.
        cards.add(_AssistantCard(turn['text'] ?? '', original: previousInput));
        previousInput = '';
      }
    }
  }

  void compose(String text) {
    if (busy) return;
    input.text = text;
    input.selection = TextSelection.collapsed(offset: text.length);
    voiceInput = false;
    inputFocus.requestFocus();
  }

  Future<void> read(String value) async {
    try {
      await tts.stop();
      if (!mounted) return;
      await tts.setLanguage('ko-KR');
      if (!mounted) return;
      await tts.speak(value.length > 500 ? value.substring(0, 500) : value);
    } catch (_) {
      if (mounted) setState(() => error = '음성 안내를 사용할 수 없어 화면에 표시합니다.');
    }
  }

  Future<void> listen() async {
    if (_startingListen) return;
    if (listening) {
      await speech.stop();
      if (mounted) setState(() => listening = false);
      return;
    }
    _startingListen = true;
    try {
      await tts.stop();
      if (!mounted) return;
      final available = await speech.initialize(
        onError: (_) {
          if (mounted) {
            setState(() {
              listening = false;
              error = '마이크 또는 음성 인식을 사용할 수 없어요. 글로 입력해주세요.';
            });
          }
        },
        onStatus: (status) {
          if (mounted && status != 'listening') {
            setState(() => listening = false);
          }
        },
      );
      if (!available) {
        if (mounted) {
          setState(
            () => error = '마이크 권한이 없거나 음성 서비스가 없어요. 텍스트 입력은 계속 사용할 수 있습니다.',
          );
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        listening = true;
        voiceInput = true;
      });
      await speech.listen(
        listenOptions: SpeechListenOptions(localeId: 'ko_KR'),
        onResult: (result) {
          if (mounted) setState(() => input.text = result.recognizedWords);
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          listening = false;
          error = '음성 연결 실패. 글로 명령을 입력해주세요.';
        });
      }
    } finally {
      _startingListen = false;
    }
  }

  Future<void> submit() async {
    if (busy || input.text.trim().isEmpty) return;
    await _privacyReady;
    if (!mounted || busy) return;
    await speech.stop();
    if (!mounted || busy) return;
    syncConversation();
    final text = input.text.trim(), voice = voiceInput;
    if (text.isEmpty) return;
    final submittedRevision = service.memory.revision;
    requestContext = service.requestContext;
    setState(() {
      busy = true;
      listening = false;
      error = null;
      progress = '앞선 대화와 지금 주방을 함께 살펴보고 있어요…';
      input.clear();
      voiceInput = false;
    });
    try {
      final previous = cards.lastOrNull;
      if (previous != null &&
          !previous.closed &&
          previous.lightCommand?.intent == AssistantIntent.recipeShopping &&
          previous.choosingShoppingRecipe) {
        final index = AssistantService.recipeChoiceNumber(text);
        final choice = index == null
            ? previous.recipes.where((r) => r.title == text).singleOrNull
            : recipeAt(previous.recipes, index);
        if (choice != null) {
          previous.closed = true;
          service.memory.remember('user', text);
          await prepareRecipeShopping(choice, text, voice || previous.voice);
          return;
        }
        if (index != null) {
          previous.closed = true;
          service.memory.remember('user', text);
          askShoppingRecipe(previous.recipes, text, voice || previous.voice);
          return;
        }
      }
      if (AssistantService.isMultiItemIntake(text)) {
        service.memory.remember('user', text);
        final previousContext = service.requestContext;
        final mode = widget.store.isDemo;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => VoiceScreen(store: widget.store, initialText: text),
          ),
        );
        if (!mounted) return;
        service.memory.syncMode(widget.store.isDemo);
        if (mode == widget.store.isDemo) {
          addCard(
            _AssistantCard(
              previousContext == service.requestContext
                  ? '재료 등록 화면에서 돌아왔어요. 재고는 바뀌지 않았어요. 다른 요청도 이어서 말씀해주세요.'
                  : '재료 등록 화면에서 돌아왔어요. 바뀐 재고를 기준으로 이어서 도와드릴게요.',
              original: text,
            ),
          );
        }
        if (mounted) setState(() => failedInput = null);
        return;
      }
      final local = AssistantService.parseLocal(text, memory: service.memory);
      final simpleCooking = local.intent.name.startsWith('cooking');
      if (!simpleCooking && AssistantService.looksLikeMultiStep(text)) {
        setState(() => progress = '복합 요청을 단계별 실행 계획으로 정리하고 있어요…');
        AssistantActionPlan? plan;
        try {
          plan = await service.planMultiStep(
            text,
            useAi: useAi,
            recipe: hasActiveCookingSession ? null : selectedRecipe,
            recipeStep: selectedRecipeStep,
          );
        } on FormatException {
          // Fall back to single-command interpretation when a multi-step
          // heuristic matches a sentence that AI prefers as a single command.
          plan = null;
        }
        checkRequestContext();
        if (plan != null && plan.steps.length >= 2) {
          service.memory.remember('user', text);
          addCard(
            _AssistantCard(
              plan.summary,
              plan: plan,
              original: text,
              voice: voice,
            ),
            conversationText: '실행 계획(${plan.steps.length}단계): ${plan.summary}',
          );
          if (mounted) setState(() => failedInput = null);
          return;
        }
      }
      final command = simpleCooking
          ? local
          : await service.interpret(
              text,
              useAi: useAi,
              recipe: hasActiveCookingSession ? null : selectedRecipe,
              recipeStep: selectedRecipeStep,
            );
      if (simpleCooking) service.memory.remember('user', text);
      checkRequestContext();
      await dispatch(command, text, voice);
      if (mounted) setState(() => failedInput = null);
    } catch (e) {
      if (mounted) {
        if (submittedRevision != service.memory.revision) {
          setState(() => error = '대화가 초기화되어 이전 요청을 중단했어요. 새로 말씀해주세요.');
          return;
        }
        setState(() {
          failedInput = text;
          failedVoice = voice;
          input.text = text;
          voiceInput = voice;
          error =
              '${e.toString().replaceFirst('Bad state: ', '').replaceFirst('FormatException: ', '')}\n입력 내용을 보관했어요. 수정하거나 다시 시도할 수 있어요.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> dispatch(AssistantCommand c, String text, bool voice) async {
    switch (c.intent) {
      case AssistantIntent.search:
      case AssistantIntent.expiring:
        final result = c.intent == AssistantIntent.search
            ? service.search(c)
            : service.expiring(c.days);
        final answer = result.isEmpty
            ? '조건에 맞는 보유 재료가 없어요.'
            : result
                  .map(
                    (b) =>
                        '${b.name} ${b.quantityLabel} · ${b.storageType.label} · ${b.expiryLabel()}',
                  )
                  .join('\n');
        addCard(
          _AssistantCard(
            result.isEmpty
                ? answer
                : '${result.length}개 묶음을 찾았어요. 아래 재료를 누르면 이어서 이야기할 수 있어요.',
            batches: result,
            original: text,
            voice: voice,
          ),
          conversationText: answer,
        );
        if (voice && readAloud) {
          await read(
            result.isEmpty ? answer : '${result.length}개 묶음을 찾았어요. $answer',
          );
        }
      case AssistantIntent.create:
        if (RegExp(r'\d+(?:\.\d+)?\s*(kg|ml|g|L|개|팩|봉|병|캔)')
                    .allMatches(text)
                    .length >
                1 ||
            RegExp(r',|그리고|하고').hasMatch(text)) {
          final previousContext = service.requestContext;
          final mode = widget.store.isDemo;
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  VoiceScreen(store: widget.store, initialText: text),
            ),
          );
          if (!mounted) return;
          service.memory.syncMode(widget.store.isDemo);
          if (mode == widget.store.isDemo) {
            addCard(
              _AssistantCard(
                previousContext == service.requestContext
                    ? '재료 등록 화면에서 돌아왔어요. 재고는 바뀌지 않았어요. 다른 요청도 이어서 말씀해주세요.'
                    : '재료 등록 화면에서 돌아왔어요. 바뀐 재고를 기준으로 이어서 도와드릴게요.',
                original: text,
              ),
            );
          }
          return;
        }
        final prepared = service.prepare(c, text);
        addCard(
          _AssistantCard(
            prepared.clarification ?? '변경 내용을 확인해주세요.',
            proposal: prepared,
            original: text,
            voice: voice,
          ),
        );
      case AssistantIntent.update:
      case AssistantIntent.consume:
      case AssistantIntent.discard:
      case AssistantIntent.move:
        final prepared = service.prepare(c, text);
        final card = _AssistantCard(
          prepared.clarification ?? '변경 내용을 확인해주세요.',
          proposal: prepared,
          original: text,
          voice: voice,
        );
        addCard(card);
        if (prepared.canExecute && !prepared.needsApproval && !voice) {
          await execute(card);
        }
      case AssistantIntent.shopping:
        if (c.item.trim().isEmpty) {
          addCard(_AssistantCard('장볼 재료 이름을 알려주세요.', original: text));
          return;
        }
        final card = _AssistantCard(
          '장보기: ${c.item}${c.quantity == null ? '' : ' ${formatQuantity(c.quantity!)}${c.unit ?? ''}'}',
          lightCommand: c,
          original: text,
          voice: voice,
        );
        addCard(card);
        if (!voice) await addShopping(card);
      case AssistantIntent.recipeShopping:
        final recommendations = service.memory.recipes;
        final selected = service.memory.selectedRecipe;
        final choices = <String, Recipe>{
          for (final r in recommendations) r.id: r,
          ?selected?.id: ?selected,
        }.values.toList();
        final index = c.recipeIndex;
        final recipe = index != null
            ? recipeAt(recommendations, index)
            : c.item.isNotEmpty
            ? choices.where((r) => r.title == c.item).singleOrNull
            : selected;
        if (recipe == null) {
          askShoppingRecipe(choices, text, voice);
          return;
        }
        await prepareRecipeShopping(recipe, text, voice);
      case AssistantIntent.recommend:
        setState(() => progress = '말씀하신 조건을 이어받아 요리를 고르고 있어요…');
        final prefs = await SharedPreferences.getInstance();
        final defaults = await CookingPreferences.load(
          isDemo: widget.store.isDemo,
        );
        final conditions = service.recommendationConditions(
          c,
          defaultPreferences: defaults.preferences,
          defaultEquipment: defaults.equipment,
        );
        checkRequestContext();
        final result = await service.ai.recommend(
          widget.store.activeBatches,
          allergies: prefs.getStringList('allergies') ?? [],
          servings: conditions.servings,
          maxMinutes: conditions.maxMinutes,
          preferences: conditions.preferences,
          equipment: conditions.equipment,
          excludedIngredients: conditions.excludedIngredients,
          selectedBatchIds: conditions.batchIds.isEmpty
              ? null
              : conditions.batchIds.toSet(),
        );
        checkRequestContext();
        service.memory.recommendation = conditions;
        AssistantService.lastRecipes = result;
        selectedRecipe = null;
        addCard(
          _AssistantCard(
            result.isEmpty
                ? '조건에 맞는 추천이 없어요.'
                : '${conditions.servings}인분 · ${conditions.maxMinutes}분 이내로 ${result.length}가지 골랐어요. 조건을 바꾸거나 마음에 드는 요리를 선택해주세요.',
            recipes: result,
            original: text,
          ),
          conversationText:
              '${result.length}개 추천: ${result.asMap().entries.map((e) => '${e.key + 1}. ${e.value.title}').join(' / ')}. ${conditions.servings}인분 · ${conditions.maxMinutes}분 이내.',
        );
      case AssistantIntent.selectRecipe:
        final index = c.recipeIndex;
        if (index == null || index > AssistantService.lastRecipes.length) {
          addCard(
            _AssistantCard('먼저 요리를 추천받거나, 표시된 번호를 선택해주세요.', original: text),
          );
          return;
        }
        final r = AssistantService.lastRecipes[index - 1];
        selectedRecipe = r;
        service.selectRecipe(r);
        addCard(
          _AssistantCard('${r.title}를 선택했어요.', recipes: [r], original: text),
        );
      case AssistantIntent.guide:
        addCard(
          _AssistantCard(
            '제품 표시와 지역별 공식 출처를 확인해주세요.',
            guideItem: c.item.isEmpty ? service.memory.lastItem : c.item,
            original: text,
          ),
        );
      case AssistantIntent.coach:
        final session = widget.store.cookingSession;
        final activeSession =
            session != null &&
            !['ended', 'completed'].contains(session['status']);
        final recipe = activeSession
            ? Recipe.fromJson(
                Map<String, dynamic>.from(session['recipe'] as Map),
              )
            : selectedRecipe;
        final question = c.question.isEmpty ? text : c.question;
        // Exact ingredient questions are answered from the saved recipe locally.
        final exact =
            recipe?.ingredients
                .where((i) => question.contains(i.name))
                .toList() ??
            <RecipeIngredient>[];
        String answer;
        if (exact.isNotEmpty && RegExp(r'얼마나|몇|수량').hasMatch(question)) {
          answer = exact
              .map(
                (i) =>
                    '${i.name}: ${i.quantity == null ? '수량 미상 · 직접 확인' : '${formatQuantity(i.quantity!)} ${i.unit}'}',
              )
              .join('\n');
        } else {
          final prefs = await SharedPreferences.getInstance();
          final defaults = await CookingPreferences.load(
            isDemo: widget.store.isDemo,
          );
          checkRequestContext();
          answer = await service.converse(
            question,
            recipe: recipe,
            step: activeSession
                ? (session['step'] as num).toInt()
                : selectedRecipeStep,
            allergies: prefs.getStringList('allergies') ?? [],
            preferences: defaults.preferences,
            equipment: defaults.equipment,
          );
          checkRequestContext();
        }
        addCard(_AssistantCard(answer, original: text, voice: voice));
        if (voice && readAloud) await read(answer);
      case AssistantIntent.cookingStart:
        await startCooking(c, text, voice);
      case AssistantIntent.cookingNext:
      case AssistantIntent.cookingPrevious:
      case AssistantIntent.cookingPause:
      case AssistantIntent.cookingResume:
      case AssistantIntent.cookingFinish:
      case AssistantIntent.cookingRead:
        await cooking(c, text, voice);
      case AssistantIntent.clarify:
        addCard(
          _AssistantCard(
            c.question.isEmpty ? '대상과 수량을 더 구체적으로 알려주세요.' : c.question,
            original: text,
          ),
        );
    }
  }

  Future<void> execute(_AssistantCard card) async {
    if (card.closed) return;
    try {
      final text = await service.execute(card.proposal!, approved: true);
      card.closed = true;
      card.text = text;
      card.undoId = widget.store.history.firstOrNull?.id;
      if (mounted) setState(() {});
      if (card.voice && readAloud) await read(text);
    } catch (e) {
      card.closed = true;
      card.text = e
          .toString()
          .replaceFirst('Bad state: ', '')
          .replaceFirst('FormatException: ', '');
      if (mounted) setState(() {});
    }
  }

  Future<void> executePlan(_AssistantCard card) async {
    syncConversation();
    final plan = card.plan;
    if (plan == null || card.closed || !cards.contains(card)) return;
    if (plan.isDemo != widget.store.isDemo ||
        plan.memoryRevision != service.memory.revision) {
      setState(() {
        card.closed = true;
        card.text = '대화 또는 보관함 상태가 변경되어 이전 실행 계획을 중단했어요. 다시 요청해주세요.';
      });
      return;
    }
    final selectedSteps = <AssistantPlanStep>[
      for (var i = 0; i < plan.steps.length; i++)
        if (i < card.planStepEnabled.length && card.planStepEnabled[i])
          plan.steps[i],
    ];
    if (selectedSteps.isEmpty) return;

    card.closed = true;
    setState(() {
      progress = '선택한 ${selectedSteps.length}개 단계를 순서대로 실행하고 있어요…';
    });

    final results = <String>[];
    final undoIds = <String>[];
    List<Recipe> recommendedRecipes = const [];
    Recipe? shoppingRecipe;
    RecipeShoppingResult? shoppingResult;
    int? shoppingUndoRev;
    PreparedAssistantAction? pausedProposal;
    var paused = false;

    bool planActive() =>
        mounted &&
        plan.isDemo == widget.store.isDemo &&
        plan.memoryRevision == service.memory.revision;

    shopping.beginUndoChain();
    try {
      for (var i = 0; i < selectedSteps.length; i++) {
        if (!planActive()) return;
        final step = selectedSteps[i];
        final cmd = step.command;
        setState(() {
          progress = '${i + 1}/${selectedSteps.length}단계 실행 중: ${step.title}';
        });
        try {
          switch (cmd.intent) {
            case AssistantIntent.consume:
            case AssistantIntent.discard:
            case AssistantIntent.update:
            case AssistantIntent.move:
            case AssistantIntent.create:
              final prepared = service.prepare(cmd, plan.originalText);
              if (!prepared.canExecute) {
                results.add(
                  '${i + 1}. ${step.title} — 확인 필요: ${prepared.clarification ?? '추가 정보가 필요해요.'}',
                );
                pausedProposal = prepared;
                paused = true;
                break;
              }
              final msg = await service.execute(prepared, approved: true);
              if (!planActive()) return;
              final historyId = widget.store.history.firstOrNull?.id;
              if (historyId != null) undoIds.add(historyId);
              results.add('${i + 1}. $msg');
            case AssistantIntent.recommend:
              final prefs = await SharedPreferences.getInstance();
              final defaults = await CookingPreferences.load(
                isDemo: widget.store.isDemo,
              );
              if (!planActive()) return;
              final allergies = prefs.getStringList('allergies') ?? [];
              AssistantCommand conditions;
              try {
                conditions = service.recommendationConditions(
                  cmd,
                  defaultPreferences: defaults.preferences,
                  defaultEquipment: defaults.equipment,
                );
              } on StateError {
                conditions = AssistantCommand(
                  intent: AssistantIntent.recommend,
                  servings: cmd.servings,
                  maxMinutes: cmd.maxMinutes,
                  preferences: cmd.preferences.isNotEmpty
                      ? cmd.preferences
                      : defaults.preferences,
                  equipment: cmd.equipment.isNotEmpty
                      ? cmd.equipment
                      : defaults.equipment,
                  excludedIngredients: cmd.excludedIngredients,
                );
              }
              final recipes = service.ai.isConfigured
                  ? await service.ai.recommend(
                      widget.store.activeBatches,
                      allergies: allergies,
                      servings: conditions.servings,
                      maxMinutes: conditions.maxMinutes,
                      preferences: conditions.preferences,
                      equipment: conditions.equipment,
                      excludedIngredients: conditions.excludedIngredients,
                      selectedBatchIds: conditions.batchIds.isEmpty
                          ? null
                          : conditions.batchIds.toSet(),
                    )
                  : AiService.demoRecipes
                        .where(
                          (r) => !AiService.hasDeclaredAllergen(r, allergies),
                        )
                        .toList();
              if (!planActive()) return;
              service.memory.recommendation = conditions;
              AssistantService.lastRecipes = recipes;
              recommendedRecipes = recipes;
              selectedRecipe = null;
              if (recipes.isNotEmpty) {
                selectedRecipe = recipes.first;
                service.selectRecipe(recipes.first);
                results.add(
                  '${i + 1}. 요리 추천 완료: ${recipes.map((r) => r.title).join(', ')}',
                );
              } else {
                results.add('${i + 1}. 조건에 맞는 추천 요리가 없어요.');
              }
            case AssistantIntent.recipeShopping:
              final recommendations = service.memory.recipes;
              final currentSelected =
                  service.memory.selectedRecipe ?? selectedRecipe;
              final choices = <String, Recipe>{
                for (final r in recommendations) r.id: r,
                ?currentSelected?.id: ?currentSelected,
              }.values.toList();
              final target = cmd.recipeIndex != null
                  ? recipeAt(recommendations, cmd.recipeIndex!)
                  : cmd.item.isNotEmpty
                  ? choices.where((r) => r.title == cmd.item).singleOrNull
                  : currentSelected ?? recommendations.firstOrNull;
              if (target == null) {
                results.add('${i + 1}. 장보기에 담을 요리를 찾지 못해 건너뛰었어요.');
              } else {
                await shopping.reload();
                if (!planActive()) return;
                final previousUndo = shopping.undoRevision;
                final result = await shopping.addRecipeToPlan(
                  target,
                  onlyIfMissing: true,
                );
                if (!planActive()) return;
                shoppingRecipe = target;
                shoppingResult = result;
                if (previousUndo != shopping.undoRevision) {
                  shoppingUndoRev = shopping.undoRevision;
                }
                results.add(
                  '${i + 1}. ${recipeShoppingText(target, result).replaceAll('\n', ' · ')}',
                );
              }
            case AssistantIntent.shopping:
              if (cmd.item.trim().isEmpty) {
                results.add('${i + 1}. 장볼 재료 이름이 비어 있어 건너뛰었어요.');
              } else {
                final previousUndo = shopping.undoRevision;
                await shopping.addManual(
                  cmd.item,
                  quantity: cmd.quantity,
                  unit: cmd.unit ?? '',
                );
                if (!planActive()) return;
                if (previousUndo != shopping.undoRevision) {
                  shoppingUndoRev = shopping.undoRevision;
                }
                results.add(
                  '${i + 1}. ${cmd.item}${cmd.quantity == null ? '' : ' ${formatQuantity(cmd.quantity!)}${cmd.unit ?? ''}'} 장보기 추가 완료',
                );
              }
            case AssistantIntent.search:
              final found = service.search(cmd);
              results.add(
                '${i + 1}. 재고 조회: ${found.isEmpty ? '일치하는 재료 없음' : found.map((b) => '${b.name} ${b.quantityLabel}').join(', ')}',
              );
            case AssistantIntent.expiring:
              final soon = service.expiring(cmd.days);
              results.add(
                '${i + 1}. 소비기한 임박(${cmd.days}일 이내): ${soon.isEmpty ? '없음' : soon.map((b) => '${b.name}(${b.expiryLabel()})').join(', ')}',
              );
            case AssistantIntent.coach:
              final question = cmd.question.isEmpty ? step.title : cmd.question;
              if (service.ai.isConfigured) {
                final prefs = await SharedPreferences.getInstance();
                final defaults = await CookingPreferences.load(
                  isDemo: widget.store.isDemo,
                );
                if (!planActive()) return;
                final answer = await service.converse(
                  question,
                  recipe: selectedRecipe,
                  step: selectedRecipeStep,
                  allergies: prefs.getStringList('allergies') ?? [],
                  preferences: defaults.preferences,
                  equipment: defaults.equipment,
                );
                if (!planActive()) return;
                results.add('${i + 1}. $answer');
              } else {
                results.add('${i + 1}. 요리 질문은 AI 연결 후 답변할 수 있어요.');
              }
            default:
              results.add('${i + 1}. ${step.title} (건너뜀)');
          }
        } catch (e) {
          final message = e
              .toString()
              .replaceFirst('Bad state: ', '')
              .replaceFirst('FormatException: ', '');
          results.add('${i + 1}. ${step.title} — 실행 중단: $message');
          paused = true;
        }
        if (paused) break;
      }
    } finally {
      shopping.endUndoChain();
    }

    if (!planActive()) return;
    final header = paused
        ? '일부 단계를 실행한 뒤 확인이 필요해 나머지 단계를 멈췄어요.'
        : '선택한 ${selectedSteps.length}개 단계를 순서대로 완료했어요.';
    final summaryCard = _AssistantCard(
      '$header\n${results.join('\n')}',
      recipes: recommendedRecipes,
      shoppingRecipe: shoppingRecipe,
      shoppingPreview: shoppingResult,
      original: plan.originalText,
      voice: card.voice,
    );
    if (undoIds.length == 1) {
      summaryCard.undoId = undoIds.first;
    } else if (undoIds.length > 1) {
      summaryCard.planUndoIds.addAll(undoIds);
    }
    summaryCard.shoppingUndoRevision = shoppingUndoRev;
    addCard(summaryCard);
    if (pausedProposal != null) {
      addCard(
        _AssistantCard(
          pausedProposal.clarification ?? '변경 내용을 확인해주세요.',
          proposal: pausedProposal,
          original: plan.originalText,
          voice: card.voice,
        ),
      );
    }
    if (card.voice && readAloud) await read(summaryCard.text);
  }

  Recipe? recipeAt(List<Recipe> choices, int number) =>
      number > 0 && number <= choices.length ? choices[number - 1] : null;

  void askShoppingRecipe(List<Recipe> choices, String text, bool voice) {
    addCard(
      _AssistantCard(
        choices.isEmpty
            ? '요리를 먼저 선택해주세요. 레시피 상세에서 도우미를 열거나 요리를 추천받을 수 있어요.'
            : '어느 요리의 부족한 재료를 담을까요? 요리를 누르거나 번호를 알려주세요.',
        recipes: choices,
        lightCommand: choices.isEmpty
            ? null
            : const AssistantCommand(intent: AssistantIntent.recipeShopping),
        original: text,
        voice: voice,
      ),
    );
  }

  String recipeShoppingText(
    Recipe recipe,
    RecipeShoppingResult result, {
    bool preview = false,
  }) {
    if (result.alreadyPlanned) return '이미 장보기 계획에 담은 요리예요. ${recipe.title}';
    if (!result.hasMissing) return '${recipe.title} · 장보기에 새로 담을 재료가 없어요.';
    return [
      preview
          ? '${recipe.title}의 부족한 재료를 장보기에 담을까요?'
          : '${recipe.title} · 장보기 계획에 반영했어요.',
      for (final item in result.amounts)
        '${item.name} ${formatQuantity(item.quantity)}${item.unit}',
      if (result.unknown.isNotEmpty) '수량 직접 확인 · ${result.unknown.join(', ')}',
    ].join('\n');
  }

  Future<void> prepareRecipeShopping(
    Recipe recipe,
    String text,
    bool voice,
  ) async {
    final initialContext = service.requestContext;
    await shopping.reload();
    if (!mounted || initialContext != service.requestContext) return;
    selectedRecipe = recipe;
    service.selectRecipe(recipe);
    final preview = shopping.previewRecipeShopping(recipe);
    final canAdd = !preview.alreadyPlanned && preview.hasMissing;
    final card = _AssistantCard(
      recipeShoppingText(recipe, preview, preview: canAdd),
      shoppingRecipe: recipe,
      shoppingPreview: preview,
      lightCommand: canAdd
          ? const AssistantCommand(intent: AssistantIntent.recipeShopping)
          : null,
      original: text,
      voice: voice,
    );
    addCard(card, remember: voice || !canAdd);
    if (canAdd && !voice) await addShopping(card);
  }

  Future<void> addShopping(_AssistantCard card) async {
    syncConversation();
    if (card.closed || !cards.contains(card)) return;
    final revision = service.memory.revision;
    bool active() =>
        mounted && service.memory.revision == revision && cards.contains(card);
    final c = card.lightCommand!;
    final previousUndo = shopping.undoRevision;
    try {
      final recipe = card.shoppingRecipe;
      if (recipe != null) {
        final expected = card.voice ? card.shoppingPreview : null;
        final result = await shopping.addRecipeToPlan(
          recipe,
          onlyIfMissing: true,
          expected: expected,
        );
        if (!active()) return;
        if (expected != null &&
            !expected.matches(result) &&
            result.hasMissing &&
            !result.alreadyPlanned) {
          card.shoppingPreview = result;
          card.text =
              '장보기 수량이 달라졌어요.\n${recipeShoppingText(recipe, result, preview: true)}';
          rememberReply(card.text);
          setState(() {});
          return;
        }
        card.shoppingPreview = result;
        card.text = recipeShoppingText(recipe, result);
      } else {
        await shopping.addManual(
          c.item,
          quantity: c.quantity,
          unit: c.unit ?? '',
        );
        if (!active()) return;
        card.text = '${c.item}를 장보기에 반영했어요. 재고는 그대로예요.';
      }
      card.closed = true;
      if (previousUndo != shopping.undoRevision) {
        card.shoppingUndoRevision = shopping.undoRevision;
      }
      rememberReply(card.text);
      setState(() {});
      if (card.voice && readAloud) await read(card.text);
    } catch (e) {
      if (!active()) return;
      setState(
        () => card.text = e
            .toString()
            .replaceFirst('Bad state: ', '')
            .replaceFirst('FormatException: ', ''),
      );
    }
  }

  Future<void> startCooking(
    AssistantCommand command,
    String text,
    bool voice,
  ) async {
    final index = command.recipeIndex;
    final recipe = index != null
        ? (index <= AssistantService.lastRecipes.length
              ? AssistantService.lastRecipes[index - 1]
              : null)
        : selectedRecipe;
    if (recipe == null) {
      addCard(
        _AssistantCard(
          '시작할 레시피를 먼저 선택해주세요. 추천 카드의 번호를 선택하거나 레시피 상세에서 요리 도우미를 열어주세요.',
          original: text,
        ),
      );
      return;
    }
    final current = widget.store.cookingSession;
    final active =
        current != null && !['ended', 'completed'].contains(current['status']);
    if (active) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('진행 중인 요리를 종료할까요?'),
          content: Text(
            '기존 조리를 종료하고 ${recipe.title}를 시작합니다. 종료만으로 재고를 차감하지 않습니다.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('종료하고 시작'),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }
    await service.startCooking(
      recipe,
      replacingSessionId: active ? current['id'] as String : null,
    );
    selectedRecipe = recipe;
    service.selectRecipe(recipe);
    final answer = '${recipe.title} 요리를 시작했어요. 1단계. ${recipe.steps.first}';
    addCard(_AssistantCard(answer, original: text, cookingRecipe: recipe));
    if (voice && readAloud) await read(answer);
  }

  Future<void> cooking(AssistantCommand c, String text, bool voice) async {
    final s = widget.store.cookingSession;
    if (s == null || ['ended', 'completed'].contains(s['status'])) {
      addCard(_AssistantCard('진행 중인 요리가 없어요. 먼저 레시피를 선택해주세요.', original: text));
      return;
    }
    final recipe = Recipe.fromJson(
      Map<String, dynamic>.from(s['recipe'] as Map),
    );
    var step = ((s['step'] as num?)?.toInt() ?? 0).clamp(
      0,
      recipe.steps.length - 1,
    );
    String status = s['status'] as String;
    if (status == 'paused' &&
        [
          AssistantIntent.cookingNext,
          AssistantIntent.cookingPrevious,
        ].contains(c.intent)) {
      addCard(_AssistantCard('일시정지 중이에요. “계속 요리”라고 말해주세요.'));
      return;
    }
    switch (c.intent) {
      case AssistantIntent.cookingNext:
        step = (step + 1).clamp(0, recipe.steps.length - 1);
      case AssistantIntent.cookingPrevious:
        step = (step - 1).clamp(0, recipe.steps.length - 1);
      case AssistantIntent.cookingPause:
        status = 'paused';
      case AssistantIntent.cookingResume:
        status = 'cooking';
      case AssistantIntent.cookingFinish:
        status = 'awaitingUsage';
      default:
        break;
    }
    if (c.intent != AssistantIntent.cookingRead) {
      await widget.store.saveCookingSessionIfCurrent({
        ...s,
        'step': step,
        'status': status,
      }, expectedSessionId: s['id'] as String);
    }
    final answer = status == 'awaitingUsage'
        ? '요리 완료를 확인했어요. 실제 사용량 확인 화면에서 확정해야 재고가 줄어듭니다.'
        : status == 'paused'
        ? '요리를 일시정지했어요.'
        : '${step + 1}단계. ${recipe.steps[step]}';
    addCard(_AssistantCard(answer, original: text, cookingRecipe: recipe));
    if ((voice && readAloud) || c.intent == AssistantIntent.cookingRead) {
      await read(answer);
    }
  }

  Future<void> safely(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e
              .toString()
              .replaceFirst('Bad state: ', '')
              .replaceFirst('FormatException: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<String> get followups {
    if (service.memory.pending != null) return const [];
    if (hasActiveCookingSession) {
      return ['다음 단계', '이 단계에서 주의할 점은?', '요리 완료'];
    }
    if (selectedRecipe != null) {
      return [
        '요리 시작',
        '이 요리에 부족한 재료가 있어?',
        '없는 재료 장보기에 담아줘',
        '더 간단하게 만들 수 있어?',
      ];
    }
    if (service.memory.recommendation != null) {
      return ['시간만 15분으로 바꿔줘', '2인분으로 바꿔줘'];
    }
    if (service.memory.lastBatchId != null) {
      return ['그걸로 추천해줘', '그 재료는 어떻게 보관해?'];
    }
    return ['오늘 뭐 먹을까?', '먼저 먹을 재료 알려줘', '지금 재료로 간단한 요리 추천해줘'];
  }

  Widget contextSummary() {
    final condition = service.memory.recommendation;
    final parts = <String>[
      if (hasActiveCookingSession) '조리 중',
      if (selectedRecipe != null) selectedRecipe!.title,
      if (service.memory.lastItem != null) '재료: ${service.memory.lastItem}',
      if (condition != null)
        '${condition.servings}인분 · ${condition.maxMinutes}분 이내',
      if (condition != null && condition.preferences.isNotEmpty)
        condition.preferences,
      if (condition != null && condition.equipment.isNotEmpty)
        condition.equipment,
      if (condition != null && condition.excludedIngredients.isNotEmpty)
        '제외: ${condition.excludedIngredients.join(', ')}',
    ];
    if (parts.isEmpty && service.memory.pending == null) {
      return const SizedBox.shrink();
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 5),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: FridgeTheme.line),
      ),
      child: Row(
        children: [
          const Icon(Icons.forum_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              service.memory.pending != null
                  ? '앞선 요청을 이어가는 중 · 필요한 정보만 답해주세요'
                  : parts.join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          IconButton(
            tooltip: '이어받은 맥락 자세히 보기',
            visualDensity: VisualDensity.compact,
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('지금 이어받은 맥락'),
                content: SingleChildScrollView(
                  child: Text(
                    [
                      ...parts,
                      if (service.memory.pending != null)
                        '확인 중인 요청: ${service.memory.pending!.item}',
                      '이 내용은 현재 대화에서만 이어집니다. 새 대화를 시작하면 초기화돼요.',
                    ].join('\n'),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('닫기'),
                  ),
                ],
              ),
            ),
            icon: const Icon(Icons.info_outline, size: 18),
          ),
        ],
      ),
    );
  }

  Future<void> conversationOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, updateSheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                title: const Text('AI로 대화 이해'),
                subtitle: const Text(
                  '입력·최근 대화·재고·요리 맥락을 AI에 보내요. 끄면 정해진 명령만 해석하며, 추천과 요리 답변은 온라인 AI를 사용해요.',
                ),
                value: useAi,
                onChanged:
                    service.ai.isConfigured &&
                        _preferences != null &&
                        !busy &&
                        !_savingAiMode
                    ? (value) async {
                        setState(() {
                          _savingAiMode = true;
                          if (!value) useAi = false;
                        });
                        updateSheet(() {});
                        try {
                          if (!await _preferences!.setBool(
                            _aiPreference,
                            value,
                          )) {
                            throw StateError('설정을 저장하지 못했어요.');
                          }
                          if (mounted) setState(() => useAi = value);
                        } catch (_) {
                          if (mounted) {
                            setState(() {
                              useAi = false;
                              error = '대화 설정을 저장하지 못했어요. 다시 시도해주세요.';
                            });
                          }
                        } finally {
                          if (mounted) setState(() => _savingAiMode = false);
                          if (ctx.mounted) updateSheet(() {});
                        }
                      }
                    : null,
              ),
              SwitchListTile(
                title: const Text('음성으로 물으면 답변 읽어주기'),
                value: readAloud,
                onChanged: (value) {
                  setState(() => readAloud = value);
                  updateSheet(() {});
                },
              ),
              TextButton(
                onPressed: () => tts.stop(),
                child: const Text('읽기 중지'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: FridgeTheme.cream,
    appBar: AppBar(
      title: const Text('주방 도우미'),
      actions: [
        IconButton(
          tooltip: '대화 설정',
          onPressed: conversationOptions,
          icon: const Icon(Icons.tune),
        ),
        IconButton(
          tooltip: '대화 맥락 초기화',
          onPressed: busy
              ? null
              : () {
                  service.memory.clear();
                  memoryRevision = service.memory.revision;
                  setState(() {
                    cards.clear();
                    selectedRecipe = null;
                    input.clear();
                    error = null;
                    failedInput = null;
                  });
                },
          icon: const Icon(Icons.edit_square),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
            decoration: const BoxDecoration(
              color: Color(0xFFF2EFE7),
              border: Border(bottom: BorderSide(color: FridgeTheme.line)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        useAi
                            ? 'AI 연결됨 · 앞선 대화와 주방 상태를 함께 참고해요'
                            : '정해진 명령으로 대화 중 · 대화 설정에서 AI 연결을 확인해요',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      _aiStatusPill(),
                    ],
                  ),
                ),
                contextSummary(),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            failedInput == null
                                ? error!
                                : '요청을 완료하지 못했어요. 입력은 보관했어요.',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (failedInput != null)
                          IconButton(
                            tooltip: error!,
                            icon: const Icon(Icons.info_outline),
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('요청 오류 상세'),
                                content: Text(error!),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text('닫기'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (busy) ...[
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        progress,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ),
                ],
                if (failedInput != null && !busy)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () {
                        input.text = failedInput!;
                        voiceInput = failedVoice;
                        submit();
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('실패한 입력 다시 시도'),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              children: [
                if (cards.isEmpty && selectedRecipe == null) ...[
                  AtelierHeroCard(
                    radius: 24,
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: const Color(0x24FFFFFF),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0x36FFFFFF),
                                ),
                              ),
                              child: const Icon(
                                Icons.auto_awesome,
                                size: 19,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 11),
                            const Expanded(
                              child: Text(
                                '잇칸 AI 주방 에이전트',
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x2E8CE0AE),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Text(
                                'AGENT',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                  color: Color(0xFFE7F9ED),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '오늘 주방에서 무엇을 도와드릴까요?\n“두부로 간단한 저녁” 다음에 “2인분으로, 맵지 않게”처럼 이어서 말해보세요.',
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.55,
                            color: Color(0xE8F4F7F4),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8, left: 2),
                    child: Text(
                      '바로 눌러 시작해 보세요',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: FridgeTheme.muted,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children:
                        [
                              (
                                '두부 쓰고 요리·장보기까지',
                                Icons.auto_awesome,
                                '두부 100g 썼고 남은 재료로 15분 요리 추천해서 없는 재료 장보기에 담아줘',
                              ),
                              ('두부 있어?', Icons.search_rounded, null),
                              (
                                '이번 주 먼저 먹을 거',
                                Icons.local_fire_department_outlined,
                                null,
                              ),
                              ('우유 1팩 추가', Icons.add_circle_outline, null),
                              ('대파 냉동실로 이동', Icons.ac_unit_rounded, null),
                              (
                                '우유 장보기 추가',
                                Icons.shopping_basket_outlined,
                                null,
                              ),
                            ]
                            .map(
                              (entry) => ActionChip(
                                avatar: Icon(
                                  entry.$2,
                                  size: 16,
                                  color: FridgeTheme.sage,
                                ),
                                backgroundColor: Colors.white,
                                side: const BorderSide(
                                  color: Color(0xFFE0DCD0),
                                ),
                                label: Text(entry.$1),
                                onPressed: () {
                                  // 긴 복합 명령은 짧은 이름으로 보여주고 입력창에는 전체 문장을 채움
                                  compose(entry.$3 ?? entry.$1);
                                },
                              ),
                            )
                            .toList(),
                  ),
                ],
                ...cards.map(cardWidget),
                if ((cards.isNotEmpty || selectedRecipe != null) &&
                    !busy &&
                    followups.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      children: followups
                          .map(
                            (text) => ActionChip(
                              visualDensity: const VisualDensity(vertical: -3),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              backgroundColor: FridgeTheme.sageSoft,
                              side: const BorderSide(color: Color(0xFFD0E0D4)),
                              label: Text(text),
                              onPressed: () => compose(text),
                            ),
                          )
                          .toList(),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: const Color(0xFFE0DCD0)),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x161A2E25),
                        blurRadius: 12,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: listening ? '듣기 종료' : '마이크로 말하기',
                        onPressed: busy ? null : listen,
                        style: IconButton.styleFrom(
                          backgroundColor: listening
                              ? FridgeTheme.terracottaSoft
                              : FridgeTheme.cream,
                          foregroundColor: listening
                              ? FridgeTheme.terracotta
                              : FridgeTheme.ink,
                        ),
                        icon: Icon(
                          listening ? Icons.stop_circle : Icons.mic_none,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: TextField(
                          controller: input,
                          focusNode: inputFocus,
                          minLines: 1,
                          maxLines: 3,
                          enabled: !busy,
                          decoration: InputDecoration(
                            filled: false,
                            isDense: true,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 6,
                            ),
                            hintText: listening
                                ? '듣고 있어요…'
                                : service.memory.pending != null
                                ? '필요한 정보만 이어서 답해주세요'
                                : cards.isEmpty
                                ? '오늘 먹을 것부터 함께 생각해요'
                                : '앞선 이야기에 이어서 물어보세요',
                          ),
                          onSubmitted: (_) => submit(),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: '명령 보내기',
                        onPressed: busy ? null : submit,
                        style: IconButton.styleFrom(
                          backgroundColor: FridgeTheme.emeraldDeep,
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.send_rounded, size: 20),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '재고 수량은 변경 내용을 확인한 뒤 반영해요.',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: FridgeTheme.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  Widget _aiStatusPill() {
    final status = _aiStatus ?? service.ai.initialStatus;
    final live = status.configured && status.reachable;
    final fg = live
        ? FridgeTheme.sage
        : status.configured
        ? FridgeTheme.amber
        : FridgeTheme.muted;
    final bg = live
        ? FridgeTheme.sageSoft
        : status.configured
        ? FridgeTheme.amberSoft
        : Colors.white;
    final icon = live
        ? Icons.cloud_done_outlined
        : status.configured
        ? Icons.cloud_sync_outlined
        : Icons.cloud_off_outlined;
    return Container(
      key: const Key('assistant-ai-status-pill'),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.24)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (live)
            Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.only(right: 4),
              decoration: const BoxDecoration(
                color: Color(0xFF28894B),
                shape: BoxShape.circle,
              ),
            )
          else ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              status.badgeLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: fg, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  String _planIntentLabel(AssistantIntent intent) => switch (intent) {
    AssistantIntent.consume => '재고 차감',
    AssistantIntent.discard => '폐기',
    AssistantIntent.update => '수량 수정',
    AssistantIntent.move => '보관 이동',
    AssistantIntent.create => '재고 추가',
    AssistantIntent.recommend => '요리 추천',
    AssistantIntent.recipeShopping => '부족 재료 장보기',
    AssistantIntent.shopping => '장보기 추가',
    AssistantIntent.search => '재고 조회',
    AssistantIntent.expiring => '임박 확인',
    AssistantIntent.coach => '요리 질문',
    _ => '확인',
  };

  Widget _planActionBadge(AssistantIntent intent) {
    final (bg, fg) = switch (intent) {
      AssistantIntent.consume || AssistantIntent.discard => (
        FridgeTheme.terracottaSoft,
        FridgeTheme.terracotta,
      ),
      AssistantIntent.recommend ||
      AssistantIntent.coach => (FridgeTheme.sageSoft, FridgeTheme.sage),
      AssistantIntent.shopping || AssistantIntent.recipeShopping => (
        FridgeTheme.amberSoft,
        FridgeTheme.amber,
      ),
      _ => (FridgeTheme.ivory, FridgeTheme.ink),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _planIntentLabel(intent),
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: fg, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget cardWidget(_AssistantCard card) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (card.original.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: FridgeTheme.cream,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: FridgeTheme.line),
              ),
              child: Text(
                '${card.voice ? '인식 문장' : '입력'}: ${card.original}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: FridgeTheme.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (card.plan != null) ...[
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: FridgeTheme.sageSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Container(
                    width: 3.5,
                    height: 14,
                    decoration: BoxDecoration(
                      color: FridgeTheme.emeraldDeep,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const SizedBox(width: 7),
                  const Icon(
                    Icons.auto_awesome,
                    size: 15,
                    color: FridgeTheme.sage,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'AI 실행 계획 (${card.plan!.steps.length}단계)',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: FridgeTheme.sage,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            card.text,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: FridgeTheme.ink,
            ),
          ),
          if (card.plan != null && !card.closed) ...[
            const SizedBox(height: 2),
            for (var i = 0; i < card.plan!.steps.length; i++)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                visualDensity: const VisualDensity(
                  horizontal: -2,
                  vertical: -4,
                ),
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                value: card.planStepEnabled[i],
                onChanged: busy
                    ? null
                    : (value) => setState(
                        () => card.planStepEnabled[i] = value ?? false,
                      ),
                title: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('${i + 1}. ${card.plan!.steps[i].title}'),
                    _planActionBadge(card.plan!.steps[i].command.intent),
                  ],
                ),
                subtitle: card.plan!.steps[i].reason.isEmpty
                    ? null
                    : Text(
                        card.plan!.steps[i].reason,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed:
                      busy || !card.planStepEnabled.any((enabled) => enabled)
                      ? null
                      : () => safely(() => executePlan(card)),
                  child: const Text('선택 단계 순서대로 실행'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          setState(() {
                            card.closed = true;
                            service.memory.pending = null;
                            card.text = '실행 계획을 취소했어요. 재고와 장보기는 바뀌지 않았습니다.';
                            rememberReply(card.text);
                          });
                        },
                  child: const Text('취소'),
                ),
              ],
            ),
          ],
          ...card.batches.map(
            (b) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(b.name),
              subtitle: Text(
                '${b.quantityLabel} · ${b.storageType.label} · ${b.expiryLabel()}',
              ),
              onTap: busy
                  ? null
                  : () {
                      service.selectBatch(b.id);
                      addCard(
                        _AssistantCard('${b.name} 묶음을 다음 대화 대상으로 선택했어요.'),
                      );
                    },
            ),
          ),
          if (card.proposal != null && !card.closed) ...[
            if (card.proposal!.before != null)
              Text(
                '변경 전: ${card.proposal!.before!.name} ${card.proposal!.before!.quantityLabel} · ${card.proposal!.before!.storageType.label}',
              ),
            if (card.proposal!.after != null)
              Text(
                '변경 후: ${card.proposal!.after!.name} ${card.proposal!.after!.quantityLabel} · ${card.proposal!.after!.storageType.label}',
              ),
            ...card.proposal!.candidates.map(
              (b) => OutlinedButton(
                onPressed: busy
                    ? null
                    : () => safely(() async {
                        card.closed = true;
                        await dispatch(
                          card.proposal!.command.withTarget(b.id),
                          card.original,
                          card.voice,
                        );
                      }),
                child: Text(
                  '${b.name} ${b.quantityLabel} · ${b.storageType.label} · ${b.expiryLabel()}',
                ),
              ),
            ),
            if (card.proposal!.canExecute)
              FilledButton(
                onPressed: busy ? null : () => safely(() => execute(card)),
                child: const Text('확인하고 반영'),
              ),
            TextButton(
              onPressed: busy
                  ? null
                  : () {
                      setState(() {
                        card.closed = true;
                        service.memory.pending = null;
                        card.text = '취소했어요. 재고는 바뀌지 않았습니다.';
                        rememberReply(card.text);
                      });
                    },
              child: const Text('취소'),
            ),
          ],
          if (card.lightCommand != null && !card.closed) ...[
            if (!card.choosingShoppingRecipe)
              FilledButton(
                onPressed: busy ? null : () => safely(() => addShopping(card)),
                child: const Text('인식 내용 확인하고 실행'),
              ),
            TextButton(
              onPressed: busy
                  ? null
                  : () {
                      setState(() {
                        card.closed = true;
                        service.memory.pending = null;
                        card.text = '취소했어요.';
                        rememberReply(card.text);
                      });
                    },
              child: const Text('취소'),
            ),
          ],
          if (card.undoId != null &&
              widget.store.canUndo &&
              widget.store.history.firstOrNull?.id == card.undoId)
            TextButton(
              onPressed: busy
                  ? null
                  : () => safely(() async {
                      await widget.store.undo(
                        card.undoId!,
                        expectedDemo: widget.store.isDemo,
                      );
                      card.undoId = null;
                      card.text += '\n변경을 되돌렸어요.';
                      rememberReply(card.text);
                    }),
              child: const Text('실행 취소'),
            ),
          if (card.planUndoIds.isNotEmpty &&
              widget.store.history.length >= card.planUndoIds.length &&
              List.generate(
                card.planUndoIds.length,
                (idx) => widget.store.history[idx],
              ).every((h) => !h.undone && h.action != 'undo') &&
              List.generate(
                    card.planUndoIds.length,
                    (idx) => widget.store.history[idx].id,
                  ).join('|') ==
                  card.planUndoIds.reversed.join('|'))
            TextButton(
              onPressed: busy
                  ? null
                  : () => safely(() async {
                      await widget.store.undoMany(
                        card.planUndoIds,
                        expectedDemo: widget.store.isDemo,
                      );
                      card.planUndoIds.clear();
                      card.text += '\n재고 변경을 모두 되돌렸어요.';
                      rememberReply(card.text);
                    }),
              child: const Text('실행 취소'),
            ),
          if (card.shoppingRecipe != null &&
              (card.shoppingPreview?.alreadyPlanned == true ||
                  card.shoppingUndoRevision != null) &&
              shopping.plans.any(
                (p) => p.recipes.any((r) => r.id == card.shoppingRecipe!.id),
              ) &&
              Actions.maybeFind<OpenShoppingListIntent>(context) != null)
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () =>
                        Actions.invoke(context, const OpenShoppingListIntent()),
              icon: const Icon(Icons.shopping_basket_outlined),
              label: const Text('장보기 목록 보기'),
            ),
          if (card.shoppingUndoRevision != null &&
              card.shoppingUndoRevision == shopping.undoRevision)
            TextButton(
              onPressed: busy
                  ? null
                  : () => safely(() async {
                      if (card.shoppingUndoRevision != shopping.undoRevision) {
                        return;
                      }
                      await shopping.undoLast();
                      if (!mounted || !cards.contains(card)) return;
                      card.shoppingUndoRevision = null;
                      card.text += '\n장보기 변경을 되돌렸어요.';
                      rememberReply(card.text);
                    }),
              child: const Text('장보기 실행 취소'),
            ),
          if (!card.choosingShoppingRecipe || !card.closed)
            ...card.recipes.asMap().entries.map(
              (e) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${e.key + 1}. ${e.value.title}'),
                subtitle: Text('${e.value.minutes}분 · ${e.value.servings}인분'),
                trailing: const Icon(Icons.chevron_right),
                onTap: busy
                    ? null
                    : card.choosingShoppingRecipe
                    ? () => safely(() async {
                        if (card.closed || !cards.contains(card)) return;
                        card.closed = true;
                        await prepareRecipeShopping(
                          e.value,
                          card.original,
                          card.voice,
                        );
                      })
                    : () {
                        setState(() => selectedRecipe = e.value);
                        service.selectRecipe(e.value);
                        rememberReply('${e.value.title}를 선택했어요.');
                        Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => RecipeScreen(
                              recipe: e.value,
                              store: widget.store,
                            ),
                          ),
                        );
                      },
              ),
            ),
          if (card.guideItem != null)
            OutlinedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => GuideScreen(
                    store: widget.store,
                    itemName: card.guideItem,
                  ),
                ),
              ),
              child: const Text('공식 처리·보관 안내 열기'),
            ),
          if (card.cookingRecipe != null)
            OutlinedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => RecipeScreen(
                    recipe: card.cookingRecipe!,
                    store: widget.store,
                    autoResume: true,
                  ),
                ),
              ),
              child: const Text('조리 · 사용량 화면 열기'),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              tooltip: '이 결과 읽기',
              onPressed: () => read(card.text),
              icon: const Icon(Icons.volume_up_outlined),
            ),
          ),
        ],
      ),
    ),
  );
}
