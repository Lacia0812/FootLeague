import '../ui/footleague_ui.dart';
import 'package:flutter/material.dart';
import 'api.dart';
import 'result_api.dart';
import 'match_center.dart';

const _maxInt32 = 2147483647;

class MatchResultPage extends StatefulWidget {
  const MatchResultPage(
    this.api,
    this.competitionId,
    this.fixtureId, {
    super.key,
  });

  final LeagueApi api;
  final String competitionId;
  final String fixtureId;

  @override
  State<MatchResultPage> createState() => _MatchResultPageState();
}

class _MatchResultPageState extends State<MatchResultPage> {
  static final _digitsOnly = RegExp(r'^\d+$');

  late final MatchResultApi _resultApi = MatchResultApi(
    widget.api,
    widget.competitionId,
    widget.fixtureId,
  );
  final _homeController = TextEditingController();
  final _awayController = TextEditingController();

  MatchResultDetail? _detail;
  bool _loading = true;
  bool _saving = false;
  String _loadError = '';
  String _saveError = '';
  Map<String, String> _fieldErrors = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _homeController.dispose();
    _awayController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = '';
    });
    try {
      final detail = await _resultApi.load();
      if (!mounted) return;
      _homeController.text = detail.result?.homeScore.toString() ?? '';
      _awayController.text = detail.result?.awayScore.toString() ?? '';
      setState(() {
        _detail = detail;
        _loading = false;
        _saveError = '';
        _fieldErrors = const {};
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.toString();
      });
    }
  }

  int? _parseScore(String raw, String field, Map<String, String> errors) {
    final text = raw.trim();
    if (text.isEmpty) {
      errors[field] = 'Vui lòng nhập số bàn thắng.';
      return null;
    }
    if (!_digitsOnly.hasMatch(text)) {
      errors[field] = 'Nhập số bàn thắng là số nguyên từ 0 đến $_maxInt32.';
      return null;
    }
    final value = int.tryParse(text);
    if (value == null || value < 0 || value > _maxInt32) {
      errors[field] = 'Nhập số bàn thắng là số nguyên từ 0 đến $_maxInt32.';
      return null;
    }
    return value;
  }

  Map<String, String> _normalizeFieldErrors(Map<String, String> raw) {
    final normalized = <String, String>{};
    for (final entry in raw.entries) {
      final lower = entry.key.toLowerCase();
      if (lower == 'homescore') {
        normalized['homeScore'] = entry.value;
      } else if (lower == 'awayscore') {
        normalized['awayScore'] = entry.value;
      } else {
        normalized[entry.key] = entry.value;
      }
    }
    return normalized;
  }

  Future<void> _save() async {
    if (_saving) return;
    final detail = _detail;
    if (detail == null || !detail.canEditResult) return;

    final errors = <String, String>{};
    final homeScore = _parseScore(_homeController.text, 'homeScore', errors);
    final awayScore = _parseScore(_awayController.text, 'awayScore', errors);
    if (errors.isNotEmpty) {
      setState(() {
        _fieldErrors = errors;
        _saveError = 'Kiểm tra lại các trường bên dưới.';
      });
      return;
    }

    setState(() {
      _saving = true;
      _saveError = '';
      _fieldErrors = const {};
    });

    try {
      final saved = await _resultApi.save(homeScore, awayScore);
      if (!mounted) return;
      if (Navigator.canPop(context)) {
        Navigator.pop(context, true);
      } else {
        _homeController.text = saved.result?.homeScore.toString() ?? '';
        _awayController.text = saved.result?.awayScore.toString() ?? '';
        setState(() {
          _detail = saved;
          _saving = false;
        });
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = e.message;
        _fieldErrors = _normalizeFieldErrors(e.fields);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    return Scaffold(
      backgroundColor: FlPalette.canvas,
      appBar: AppBar(
        title: const Text('Kết quả trận đấu'),
        backgroundColor: Colors.white,
        foregroundColor: FlPalette.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: FlPalette.border),
        ),
        actions: [
          IconButton(
            onPressed: (_loading || _saving) ? null : _load,
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(context, detail),
    );
  }

  Widget _buildBody(BuildContext context, MatchResultDetail? detail) {
    if (_loading && detail == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: FlPalette.green),
            SizedBox(height: 12),
            Text(
              'Đang tải kết quả…',
              style: TextStyle(fontSize: 15, color: FlPalette.muted),
            ),
          ],
        ),
      );
    }

    if (detail == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: FlPalette.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  color: Theme.of(context).colorScheme.error,
                  size: 36,
                ),
                const SizedBox(height: 12),
                Text(
                  _loadError,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    color: FlPalette.ink,
                    height: 1.4,
                  ),
                  softWrap: true,
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: FlPalette.soft,
                    foregroundColor: FlPalette.deep,
                    side: const BorderSide(color: FlPalette.green, width: 1.5),
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Thử lại'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final result = detail.result;
    final canEdit = detail.canEditResult;
    final extraErrors = _fieldErrors.entries
        .where((e) => e.key != 'homeScore' && e.key != 'awayScore')
        .map((e) => e.value)
        .toList();

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        MatchCenterShortcut(
          widget.api,
          widget.competitionId,
          widget.fixtureId,
          onReturn: _load,
        ),
        if (_loadError.isNotEmpty) ...[
          _ErrorBanner(
            message: _loadError,
            actionLabel: 'Thử lại',
            onAction: _loading ? null : _load,
          ),
          const SizedBox(height: 12),
        ],
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: FlPalette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: result == null
                            ? const Color(0xFFEEF2EE)
                            : FlPalette.soft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        result == null
                            ? 'Chưa có kết quả'
                            : 'Tỉ số đã lưu: ${result.homeScore} - ${result.awayScore}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: result == null
                              ? FlPalette.muted
                              : FlPalette.deep,
                        ),
                        softWrap: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                canEdit
                    ? 'Nhập số bàn thắng nguyên không âm cho cả hai đội.'
                    : 'Chế độ chỉ xem. Chỉ Ban tổ chức mới có quyền cập nhật tỉ số.',
                style: const TextStyle(
                  fontSize: 14,
                  color: FlPalette.muted,
                  height: 1.4,
                ),
                softWrap: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: FlPalette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TeamScoreRow(
                sideLabel: 'Chủ nhà',
                isHome: true,
                teamName: detail.homeTeamName,
                canEdit: canEdit,
                controller: _homeController,
                fieldKey: const Key('homeScoreField'),
                readOnlyScore: result?.homeScore.toString() ?? '–',
                errorText: _fieldErrors['homeScore'],
                enabled: !_saving && !_loading,
                onChanged: () {
                  if (_fieldErrors.containsKey('homeScore')) {
                    setState(() {
                      final next = Map<String, String>.from(_fieldErrors);
                      next.remove('homeScore');
                      _fieldErrors = next;
                    });
                  }
                },
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Divider(height: 1, color: FlPalette.border),
              ),
              _TeamScoreRow(
                sideLabel: 'Đội khách',
                isHome: false,
                teamName: detail.awayTeamName,
                canEdit: canEdit,
                controller: _awayController,
                fieldKey: const Key('awayScoreField'),
                readOnlyScore: result?.awayScore.toString() ?? '–',
                errorText: _fieldErrors['awayScore'],
                enabled: !_saving && !_loading,
                onChanged: () {
                  if (_fieldErrors.containsKey('awayScore')) {
                    setState(() {
                      final next = Map<String, String>.from(_fieldErrors);
                      next.remove('awayScore');
                      _fieldErrors = next;
                    });
                  }
                },
              ),
            ],
          ),
        ),
        if (_saveError.isNotEmpty || extraErrors.isNotEmpty) ...[
          const SizedBox(height: 14),
          _ErrorBanner(
            message: [
              if (_saveError.isNotEmpty) _saveError,
              ...extraErrors,
            ].join('\n'),
          ),
        ],
        if (canEdit) ...[
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: FlPalette.green,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(54),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: (_saving || _loading) ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(_saving ? 'Đang lưu…' : 'Lưu kết quả'),
          ),
        ],
      ],
    );
  }
}

class _TeamScoreRow extends StatelessWidget {
  const _TeamScoreRow({
    required this.sideLabel,
    required this.isHome,
    required this.teamName,
    required this.canEdit,
    required this.controller,
    required this.fieldKey,
    required this.readOnlyScore,
    required this.errorText,
    required this.enabled,
    required this.onChanged,
  });

  final String sideLabel;
  final bool isHome;
  final String teamName;
  final bool canEdit;
  final TextEditingController controller;
  final Key fieldKey;
  final String readOnlyScore;
  final String? errorText;
  final bool enabled;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    final hasError = errorText != null && errorText!.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isHome ? FlPalette.soft : const Color(0xFFEEF2EE),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      sideLabel,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: isHome ? FlPalette.deep : FlPalette.muted,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    teamName,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: FlPalette.ink,
                      height: 1.35,
                    ),
                    softWrap: true,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (canEdit)
              SizedBox(
                width: 88,
                child: TextFormField(
                  key: fieldKey,
                  controller: controller,
                  enabled: enabled,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: FlPalette.ink,
                  ),
                  onChanged: (_) => onChanged(),
                  decoration: InputDecoration(
                    hintText: '–',
                    hintStyle: const TextStyle(color: FlPalette.muted),
                    filled: true,
                    fillColor: FlPalette.canvas,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 12,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: hasError ? errorColor : FlPalette.border,
                        width: hasError ? 1.5 : 1,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: hasError ? errorColor : FlPalette.green,
                        width: 1.8,
                      ),
                    ),
                    disabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: FlPalette.border),
                    ),
                  ),
                ),
              )
            else
              Container(
                constraints: const BoxConstraints(minWidth: 56),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: readOnlyScore == '–'
                      ? FlPalette.canvas
                      : FlPalette.soft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: FlPalette.border),
                ),
                child: Text(
                  readOnlyScore,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: readOnlyScore == '–'
                        ? FlPalette.muted
                        : FlPalette.deep,
                  ),
                ),
              ),
          ],
        ),
        if (hasError) ...[
          const SizedBox(height: 8),
          Text(
            errorText!,
            style: TextStyle(
              color: errorColor,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
            softWrap: true,
          ),
        ],
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, this.actionLabel, this.onAction});

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            style: TextStyle(
              color: scheme.error,
              fontSize: 14,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
            softWrap: true,
          ),
          if (actionLabel != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}
