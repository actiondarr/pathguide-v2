import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../settings/app_settings.dart';
import '../tts/flutter_tts_speaker.dart';

/// Practice is local and never opens a task, a sensor or a network service.
Future<void> showUsageGuide(BuildContext context, {AppSettings? settings}) {
  final language = settings?.language ?? context.appLanguage;
  return showDialog<void>(
    context: context,
    builder: (_) => AppLanguageScope(
      language: language,
      child: _PracticeGuide(
        language: language,
        speed: settings?.speechSpeed ?? SpeechSpeed.normal,
      ),
    ),
  );
}

const _scenarios = [
  (
    '即時辨識同播報設定',
    'Recognition and speech',
    '在即時辨識揀「辨識設定」。今次自動播報只影響今次。即使冇聽到物件，前面都未必安全。要用場景描述，先停喺安全位置。描述畫面唔係導航指示。',
    'In live recognition, open recognition settings. Automatic speech for this session affects this session only. Silence does not mean the way is clear. Stop in a safe place before using scene description. A description is not a navigation instruction.',
    '例子：畫面左邊有人。只係鏡頭入面嘅位置，唔係距離或避障指示。',
    'Example: Person on the left of the image. This is a position in the image, not a distance or an instruction to avoid an obstacle.',
  ),
  (
    '搜尋目的地同戶外導航',
    'Search and outdoor guidance',
    '先選擇地點，再核對名稱、地址同路線。揀搜尋結果唔會自動出發。真實地圖搜尋需要網絡。',
    'Choose a place. Check its name, address and route before starting. Selecting a search result does not start navigation. Real map search needs a connection.',
    '例子：搵到一個地點。請核對名稱同地址。',
    'Example: One place found. Check its name and address.',
  ),
  (
    '熟悉路線同缺口',
    'Familiar routes and gaps',
    '熟悉路線係已錄製嘅路線。先揀路線。如有已確認回程，可以揀方向。同行者確認連通唔等於已有 GPS 或轉向提示。',
    'Familiar Routes are routes that were recorded. Select a route, then choose a direction if a verified return is available. A companion’s connection note does not provide GPS or turns for that section.',
    '例子：同行者確認呢段連通，但未錄到行路方向。下一段要再核對位置。',
    'Example: A companion confirmed the connection. No walking directions were recorded here. Check the position again at the next section.',
  ),
  (
    '商場導航同轉樓層',
    'Mall navigation and floor changes',
    '預先揀已錄店舖，到已接駁入口時企定。App 要核對實際位置同面向。只揀商場而未揀店，要有已配對路網先會提供選店。出升降機後企定，對準固定樓層標誌。',
    'For a preselected recorded shop, stop at its linked entrance. The app checks position and facing. If only the mall was selected, the app offers shops only for a matched recorded map. After leaving the lift, stop and face the fixed floor sign.',
    '例子：仲未確認樓層同出口，方向提示已停。請企定再核對。',
    'Example: Floor and exit not confirmed. Directions paused. Stand still to check again.',
  ),
  (
    '同行者錄路同補錄',
    'Companion recording and repairs',
    '同行者可先錄已行嘅路段。到達前停低影前面，再喺實際地標拍另一張。覆核後先儲存。可喺路線預覽補錄有問題嘅路段。',
    'Record the section walked. Stop before reaching the landmark and photograph the view ahead. Take another photo at the actual landmark. Review before saving. Open the route preview to repair a problem section.',
    '例子：呢張係到達前嘅畫面。請到實際地標停低，再拍到達點。',
    'Example: This is the before-arrival view. Stop at the actual landmark to photograph the arrival point.',
  ),
  (
    '中斷、失位同求助',
    'Interruptions, lost position and help',
    '定位唔清楚時唔好跟舊方向。停喺安全位置，聽狀態，再按提示核對。相機或定位權限被拒時，可到 iPhone 設定更改，再返 App 重試。需要時可暫停導航並求助。繼續用白杖等平時使用嘅工具。',
    'Do not follow an old direction after losing position. Stop in a safe place, listen to the status, then recheck. If camera or location access is denied, review the permission in iPhone Settings, then return and retry. You can pause guidance and get help. Keep using your usual mobility aid, such as a white cane.',
    '例子：未能確認位置，方向提示已停。',
    'Example: Position not confirmed. Directions paused.',
  ),
];

class _PracticeGuide extends StatefulWidget {
  const _PracticeGuide({required this.language, required this.speed});
  final AppLanguage language;
  final SpeechSpeed speed;
  @override
  State<_PracticeGuide> createState() => _PracticeGuideState();
}

class _PracticeGuideState extends State<_PracticeGuide>
    with WidgetsBindingObserver {
  int? _index;
  bool _details = false;
  FlutterTtsSpeaker? _voice;
  int _generation = 0;
  bool _playing = false;
  bool _failed = false;
  bool _completed = false;
  String t(String zh, String en) =>
      widget.language == AppLanguage.english ? en : zh;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _invalidate();
    super.dispose();
  }

  void _invalidate() {
    ++_generation;
    final v = _voice;
    if (v != null && _playing) unawaited(v.stop());
    _playing = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && mounted && _playing) {
      setState(_invalidate);
    }
  }

  void _select(int? i, {bool details = false}) => setState(() {
    _invalidate();
    _index = i;
    _details = details;
    _failed = false;
    _completed = false;
  });
  Future<void> _play() async {
    final i = _index;
    if (i == null || _playing) return;
    final gen = ++_generation;
    setState(() {
      _playing = true;
      _failed = false;
      _completed = false;
    });
    final speaker = _voice ??= FlutterTtsSpeaker(
      language: widget.language,
      speechRate: widget.speed.rate,
      cantoneseOnly: widget.language == AppLanguage.chinese,
    );
    try {
      final available = await speaker.initialize();
      if (!mounted || gen != _generation) return;
      if (available == null) throw StateError('No local voice');
      final s = _scenarios[i];
      await speaker.speak(
        t('只係示範，唔係真實導航。', 'Practice only, not live guidance. ') +
            t(s.$5, s.$6) +
            t(' 示範完畢。', ' End of practice.'),
      );
      if (mounted && gen == _generation) {
        setState(() {
          _playing = false;
          _completed = true;
        });
      }
    } catch (_) {
      if (mounted && gen == _generation) {
        setState(() {
          _playing = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = _index;
    final scenario = i == null ? null : _scenarios[i];
    String label(int index) => t(_scenarios[index].$1, _scenarios[index].$2);
    return AlertDialog(
      key: ValueKey(("guide-screen", i, _details)),
      scrollable: true,
      title: Semantics(
        header: true,
        child: AppText(
          _details
              ? t('詳細操作指南', 'Full instructions')
              : i != null
              ? label(i)
              : t('使用教學', 'Getting started'),
        ),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_details)
              Text(_fullText(context))
            else if (scenario != null) ...[
              Text(t(scenario.$3, scenario.$4)),
              const Divider(height: 28),
              Text(
                t('試聽內容（示範）', 'Practice script'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(t(scenario.$5, scenario.$6)),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const ValueKey('guide-sample-play'),
                onPressed: _playing ? null : _play,
                icon: const Icon(Icons.volume_up),
                label: Text(t('試聽示範', 'Play example')),
              ),
              OutlinedButton(
                key: const ValueKey('guide-sample-stop'),
                onPressed: _playing ? () => setState(_invalidate) : null,
                child: Text(t('停止試聽', 'Stop example')),
              ),
              if (_failed || _completed)
                Semantics(
                  liveRegion: _failed,
                  child: Text(
                    _failed
                        ? t(
                            '本機語音未能播放，可用讀屏讀上面嘅示範文字。',
                            'Device voice unavailable. Use your screen reader to read the example above.',
                          )
                        : t('示範完畢', 'Example finished'),
                  ),
                ),
            ] else ...[
              Text(
                t(
                  '揀一個情境試聽。示範唔會開相機、定位或真正導航。',
                  'Choose an example to hear. Practice does not open the camera, locate you or start guidance.',
                ),
              ),
              const Divider(),
              for (var n = 0; n < _scenarios.length; n++)
                ListTile(
                  key: ValueKey('guide-scenario-$n'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(label(n)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _select(n),
                ),
              OutlinedButton(
                key: const ValueKey('guide-details'),
                onPressed: () => _select(null, details: true),
                child: Text(t('詳細操作指南', 'Full instructions')),
              ),
            ],
            if (i != null || _details)
              TextButton(
                key: const ValueKey('guide-back-scenarios'),
                onPressed: () => _select(null),
                child: Text(t('返回情境列表', 'Back to examples')),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(56, 56)),
          onPressed: () => Navigator.of(context).pop(),
          child: const AppText('關閉教學'),
        ),
      ],
    );
  }
}

String _fullText(BuildContext context) =>
    [
          context.tr(
            '在首頁選擇「即時物件辨識」。首次使用可選「返回」或「開相機開始辨識」。首次使用需要允許相機權限。\n\n'
            '把手機後置相機朝向要辨識的環境，保持穩定；避免手指遮住鏡頭。\n\n'
            '按「AI 助手」開啟對話。要查詢目前畫面，按「更多操作」再揀「問目前畫面」，用左、中、右按鍵或輸入「垃圾桶喺邊？」查詢最新畫面。支援離線粵語嘅 iPhone 可按「粵語提問（離線）」再講，按「停止收音」取消。最多讀三項。\n\n要重聽目前結果，請按「更多操作」。「辨識設定」可開關物件標籤。「今次自動播報」同「所有行程：播報物件名稱」都開啟時，先可以自動讀出辨識到嘅物件；「暫停辨識」會停止相機及播報。模型、門檻、合成路線及相機試驗位於「設定 → 開發測試」，各入口會說明用途及限制。'
            '中斷後返回 App 會自動恢復辨識；手動暫停則需要按「繼續辨識」。\n\n'
            '開啟 VoiceOver 後，可左右輕掃選擇項目，再雙擊啟動目前項目；'
            '雙擊不需要落在按鈕的位置。Android 請使用 TalkBack 的標準操作。\n\n'
            '讀屏開啟時同樣會自動播報物件，不需要逐次按按鈕取得結果。'
            '基本辨識提示物件名稱及可確認的畫面方位，沒有辨識結果不代表前方安全；不提供扶手電梯方向或避障指令。\n\n'
            '測距試驗位於「設定 → 開發測試」。站定後才開始，只在支援裝置提供鏡頭至可信表面的粗略距離；不是物件最近邊緣、行走距離或可通行判斷。'
            '缺乏可靠深度時顯示「距離未知」，不可用作避障。\n\n',
          ),
          context.tr(
            '「AI智能助手」會直接開對話，不強制拍攝。可以打字、粵語語音輸入，或拍攝及選相。開啟 VoiceOver 時語音取景拍攝提供提示；直放手機，跟提示移動鏡頭，再按拍攝。對準可見文字未必影齊全頁。',
          ),
          context.tr(
            '按送出才傳送問題、有限對話上下文及已加入的相片；語音只填入問題，不會自動送出。可以繼續追問、朗讀或停止。無網絡或 AI 未就緒時，有相片可按「離線讀相片文字」離線閱讀；無相片不能離線對話。開始新對話會清除今次暫存內容。',
          ),
          '\n\n',
          context.tr(
            '在「路線導航」揀「照熟路行」或「搜尋目的地」。已在商場內，可揀「商場導航」。iPhone 同行者可用「錄路及管理（同行者）」錄製路線。出發前先核對名稱、地址及步行路線。'
            '導航期間可以重播下一步、查詢位置、暫停或結束。想用「AI 助手」，請先停低，按「AI 助手」再確認暫停導航。目的地會保留，返回後要重新核對位置先可以繼續。切到背景即暫停，返回後需按繼續導航。'
            '定位不足時停止精確指示；普通地圖目的地需自行確認入口。路線的樓梯、升降機及入口未經實地核實。'
            '收藏只存在此手機，使用時重新計算路線；Android 需要 Google Play 服務及已配置的路線服務。\n\n'
            '戶外錄路暫停後，留在原位，按「原地繼續」並站定，等聽到已繼續錄製才起步。未能核對時可重試，或按「繼續錄製（有缺口）」保留缺口繼續。按「結束錄製並覆核」查看完整已錄軌跡及缺口。可先保存及使用已核對路段，未核對缺口暫停錄路指引；補錄缺段屬自選。長按已錄戶外路線或商場，或用預覽按鈕查看路線圖。\n\n'
            'iPhone 可喺「搜尋目的地」搵已錄店舖。核對商場同樓層，按開始導航。到已連接入口企定，鏡頭向前，核對成功會自動接續，唔使撳掣或開啟物件辨識。乘升降機時步行提示會暫停，到出口請企定，對準固定樓層牌。只到入口嘅行程會預先說明。\n\n另選普通地圖地點後可預選室內路線。接近目的地時按「核對入口或結束」，親自核對入口後可接續室內導航。核對商場入口及目標店舖後，仍需實際起點及面向證據。已在商場內，亦可返回「路線導航」揀「商場導航」，選已錄店舖後開始核對位置及面向；未認到位置，可按「選擇我身處嘅位置」。\n\n'
            '戶外導航、重行及商場導航期間，按「暫停導航並求助」，核對緊急聯絡人後按聯絡按鈕開啟系統撥號。關閉求助後需手動恢復導航。\n\n首頁右上角可開啟「設定與使用教學」，管理帳號、緊急聯絡人、語言及語速。基本辨識毋須登入。個人模型照片須另外配置及同意。你可以關閉教學，之後從設定再次閱讀。',
          ),
        ]
        .join('')
        .replaceAll('按送出才傳送問題', '有網絡時，按「送出」或「AI 讀相片」才會傳送相關問題')
        .replaceAll(
          'Only Send uploads',
          'When online, Send or Read photo with AI uploads',
        )
        .replaceAll('照熟路行', '熟悉路線')
        .replaceAll('Follow a familiar route', 'Familiar Routes')
        .replaceAll('Search for a destination', 'Search Destination')
        .replaceAll('Mall navigation', 'Mall Navigation');
