import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../services/api_service.dart';
import '../services/webrtc_service.dart';

class RoomScreen extends StatefulWidget {
  final int roomId;
  final String initialRoomName;

  const RoomScreen({super.key, required this.roomId, required this.initialRoomName});

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

class _RoomScreenState extends State<RoomScreen> {
  late final NativeWebRtcService _rtc;
  Timer? _pollTimer;
  bool _pollInFlight = false;

  int _activeTab = 0; // 0 = PTT Zello, 1 = Anggota, 2 = Antrean
  int _lastSignalId = 0;
  int _lastEventId = 0;
  bool _isHoldingPtt = false;
  bool _isHoldingOverride = false;
  bool _hasFloor = false;

  String _audioStatus = 'Menyiapkan Audio...';
  bool _audioReady = false;

  Map<String, dynamic>? _roomData;
  Map<String, dynamic>? _floor;
  Map<String, dynamic>? _latestEmergency;
  int _dismissedEmergencyId = 0;
  List<Map<String, dynamic>> _members = [];
  List<Map<String, dynamic>> _queue = [];

  int get _myUserId => (ApiService.instance.currentUser?['id'] as num?)?.toInt() ?? 0;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _rtc = NativeWebRtcService(
      onStatusChange: (text, ready) {
        if (mounted) {
          setState(() {
            _audioStatus = text;
            _audioReady = ready;
          });
        }
      },
    );
    _start();
  }

  Future<void> _start() async {
    await _rtc.init(widget.roomId, _myUserId);
    await _pollState();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 800), (_) => _pollState());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _rtc.destroy();
    WakelockPlus.disable();
    super.dispose();
  }

  Future<void> _pollState() async {
    if (_pollInFlight || !mounted) return;
    _pollInFlight = true;
    try {
      final data = await ApiService.instance.pollState(
        widget.roomId,
        _lastSignalId,
        _isHoldingPtt || _isHoldingOverride,
      );

      final signals = (data['signals'] as List<dynamic>? ?? []);
      for (final raw in signals) {
        final sig = Map<String, dynamic>.from(raw as Map);
        final sid = (sig['id'] as num).toInt();
        if (sid > _lastSignalId) _lastSignalId = sid;
        await _rtc.handleSignal(sig);
      }

      final members = (data['members'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final queue = (data['queue'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final floor = Map<String, dynamic>.from(data['floor'] as Map);

      final onlineIds = members.where((m) => m['is_online'] == true).map((m) => (m['id'] as num).toInt()).toList();
      await _rtc.syncPeers(onlineIds);

      final speakerId = (floor['speaker_user_id'] as num?)?.toInt();
      final amISpeaker = speakerId == _myUserId;
      if (_hasFloor && !amISpeaker) {
        _hasFloor = false;
        _isHoldingPtt = false;
        _isHoldingOverride = false;
      }
      _rtc.setMicEnabled(amISpeaker);
      _rtc.setActiveSpeaker(speakerId);

      // Event feedback (Haptic & SystemSound)
      final evId = (floor['last_event_id'] as num?)?.toInt() ?? 0;
      if (_lastEventId == 0) {
        _lastEventId = evId;
      } else if (evId > _lastEventId) {
        _lastEventId = evId;
        final evType = (floor['last_event_type'] ?? '').toString();
        final evTarget = (floor['last_event_target'] as num?)?.toInt();
        if (evType == 'mic_open' || evType == 'mic_close') {
          HapticFeedback.lightImpact();
          SystemSound.play(SystemSoundType.click);
        } else if (evType == 'turn_ready' && evTarget == _myUserId) {
          HapticFeedback.heavyImpact();
        } else if (evType == 'force_mute' || evType == 'emergency') {
          HapticFeedback.heavyImpact();
        }
      }

      if (mounted) {
        setState(() {
          _roomData = Map<String, dynamic>.from(data['room'] as Map);
          _floor = floor;
          _members = members;
          _queue = queue;
          _latestEmergency = data['latest_emergency'] != null
              ? Map<String, dynamic>.from(data['latest_emergency'] as Map)
              : null;
        });
      }
    } catch (e) {
      if (e is ApiException && e.data != null && (e.data!['kicked'] == true || e.data!['banned'] == true)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
          Navigator.of(context).pop();
        }
      }
    } finally {
      _pollInFlight = false;
    }
  }

  Future<void> _handlePttPress() async {
    if (_floor == null) return;
    HapticFeedback.mediumImpact();

    final speakerId = (_floor!['speaker_user_id'] as num?)?.toInt();
    final pendingId = (_floor!['pending_user_id'] as num?)?.toInt();
    final amISpeaker = speakerId == _myUserId;
    final isMyTurn = pendingId == _myUserId;
    final busyByOther = (speakerId != null && !amISpeaker) || (pendingId != null && !isMyTurn);

    if (busyByOther) {
      final amInQueue = _queue.any((q) => (q['user_id'] as num).toInt() == _myUserId);
      try {
        if (amInQueue) {
          await ApiService.instance.queueLeave(widget.roomId);
        } else {
          await ApiService.instance.queueJoin(widget.roomId);
        }
        await _pollState();
      } catch (_) {}
      return;
    }

    if (_isHoldingPtt) return;
    _isHoldingPtt = true;
    try {
      final res = await ApiService.instance.pttDown(widget.roomId);
      if (res['granted'] == true) {
        _hasFloor = true;
        _rtc.setMicEnabled(true);
        await _pollState();
      } else {
        _isHoldingPtt = false;
        if (mounted && res['message'] != null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res['message'].toString())));
        }
      }
    } catch (_) {
      _isHoldingPtt = false;
    }
  }

  Future<void> _handlePttRelease() async {
    if (!_isHoldingPtt && !_isHoldingOverride) return;
    _isHoldingPtt = false;
    _isHoldingOverride = false;
    _hasFloor = false;
    _rtc.setMicEnabled(false);
    HapticFeedback.lightImpact();
    try {
      await ApiService.instance.pttUp(widget.roomId);
      await _pollState();
    } catch (_) {}
  }

  Future<void> _handleOverridePress() async {
    if (_isHoldingOverride) return;
    HapticFeedback.heavyImpact();
    _isHoldingOverride = true;
    try {
      final res = await ApiService.instance.overridePtt(widget.roomId);
      if (res['granted'] == true) {
        _hasFloor = true;
        _rtc.setMicEnabled(true);
        await _pollState();
      }
    } catch (_) {
      _isHoldingOverride = false;
    }
  }

  Future<void> _leaveRoomExplicitly() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1E2A),
        title: const Text('Keluar Room?'),
        content: const Text('Urutan login Anda di room ini akan direset jika keluar.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Keluar'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ApiService.instance.leaveRoom(widget.roomId).catchError((_) {});
      if (mounted) Navigator.of(context).pop();
    }
  }

  String _fmtSec(int? s) {
    final v = (s ?? 0).clamp(0, 86400);
    final m = (v ~/ 60).toString().padLeft(2, '0');
    final r = (v % 60).toString().padLeft(2, '0');
    return '$m:$r';
  }

  @override
  Widget build(BuildContext context) {
    final roomName = (_roomData?['name'] ?? widget.initialRoomName).toString();
    final perms = (_roomData?['my_permissions'] as Map?) ?? {};
    final canOverride = perms['force_mute_override'] == true;

    final speakerId = (_floor?['speaker_user_id'] as num?)?.toInt();
    final pendingId = (_floor?['pending_user_id'] as num?)?.toInt();
    final amISpeaker = speakerId == _myUserId;
    final isMyTurn = pendingId == _myUserId;
    final amInQueue = _queue.any((q) => (q['user_id'] as num).toInt() == _myUserId);
    final busyByOther = (speakerId != null && !amISpeaker) || (pendingId != null && !isMyTurn);

    final showEmergency = _latestEmergency != null &&
        (_latestEmergency!['id'] as num).toInt() != _dismissedEmergencyId;

    return Scaffold(
      appBar: AppBar(
        title: Text(roomName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        actions: [
          TextButton(
            onPressed: _leaveRoomExplicitly,
            child: const Text('Keluar', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
      body: Column(
        children: [
          // 3 Tab Mode Zello
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                _buildTab(0, '🎙️ PTT'),
                const SizedBox(width: 6),
                _buildTab(1, '👥 Anggota (${_members.length})'),
                const SizedBox(width: 6),
                _buildTab(2, '✋ Antrean (${_queue.length})'),
              ],
            ),
          ),

          if (showEmergency)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color.fromRGBO(239, 68, 68, 0.25),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.redAccent),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '🚨 DARURAT (${_latestEmergency!['matched_keyword']}): ${_latestEmergency!['display_name']} — "${_latestEmergency!['transcript']}"',
                      style: const TextStyle(fontSize: 12, color: Colors.white),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => _dismissedEmergencyId = (_latestEmergency!['id'] as num).toInt()),
                  ),
                ],
              ),
            ),

          if (isMyTurn)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color.fromRGBO(245, 158, 11, 0.24),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber),
              ),
              child: Text(
                '🔔 Giliran Anda! Tahan tombol PTT sekarang (${_floor?['pending_remaining_sec'] ?? 0} dtk)',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),

          Expanded(
            child: _activeTab == 0
                ? _buildZelloStage(
                    amISpeaker: amISpeaker,
                    isMyTurn: isMyTurn,
                    amInQueue: amInQueue,
                    busyByOther: busyByOther,
                    canOverride: canOverride,
                    speakerId: speakerId,
                  )
                : _activeTab == 1
                    ? _buildMembersList()
                    : _buildQueueList(),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(int idx, String label) {
    final active = _activeTab == idx;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _activeTab = idx),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF232838) : const Color(0xFF1A1E2A),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: active ? const Color(0xFF5865F2) : Colors.white12),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: active ? Colors.white : Colors.grey,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildZelloStage({
    required bool amISpeaker,
    required bool isMyTurn,
    required bool amInQueue,
    required bool busyByOther,
    required bool canOverride,
    required int? speakerId,
  }) {
    Color ringColor = const Color(0xFF5865F2);
    String pillText = 'SALURAN KOSONG';
    String speakerLabel = 'Siap Bicara';
    String btnIcon = '🎙️';
    String btnLabel = 'TAHAN BICARA';
    String btnSub = 'Push-to-Talk';

    if (amISpeaker) {
      ringColor = const Color(0xFFEF4444);
      pillText = 'MENGIRIM SUARA (TX)';
      speakerLabel = 'Anda Sedang Bicara';
      btnIcon = '🔴';
      btnLabel = 'SEDANG BICARA';
      btnSub = 'Lepas untuk berhenti';
    } else if (isMyTurn) {
      ringColor = const Color(0xFFF59E0B);
      pillText = 'GILIRAN ANDA';
      speakerLabel = 'Silakan Buka Mic!';
      btnIcon = '🔔';
      btnLabel = 'TAHAN BICARA';
      btnSub = 'Giliran Anda sekarang';
    } else if (speakerId != null) {
      ringColor = amInQueue ? const Color(0xFFF59E0B) : const Color(0xFF10B981);
      pillText = 'MENERIMA SUARA (RX)';
      speakerLabel = (_floor?['speaker_name'] ?? 'Anggota').toString();
      btnIcon = '✋';
      btnLabel = amInQueue ? 'BATAL ANTREAN' : 'MASUK ANTREAN';
      btnSub = amInQueue ? 'Anda sedang antre' : 'Ketuk untuk minta giliran';
    }

    final timerText = speakerId != null
        ? ((_roomData?['max_speak_seconds'] ?? 0) > 0
            ? 'Sisa ${_fmtSec((_floor?['speaker_remaining_sec'] as num?)?.toInt())}'
            : _fmtSec((_floor?['speaker_elapsed_sec'] as num?)?.toInt()))
        : null;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF232838),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(pillText, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: ringColor)),
              ),
              const SizedBox(height: 8),
              Text(speakerLabel, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              if (timerText != null) ...[
                const SizedBox(height: 6),
                Text(timerText, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF34D399))),
              ],
            ],
          ),

          // Tombol PTT Bundar Raksasa Ala Zello
          Listener(
            onPointerDown: (_) => _handlePttPress(),
            onPointerUp: (_) => _handlePttRelease(),
            onPointerCancel: (_) => _handlePttRelease(),
            child: Container(
              width: 225,
              height: 225,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF171B26),
                border: Border.all(color: ringColor, width: 7),
                boxShadow: [
                  BoxShadow(color: ringColor.withAlpha(110), blurRadius: 28, spreadRadius: 2),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(btnIcon, style: const TextStyle(fontSize: 44)),
                  const SizedBox(height: 6),
                  Text(btnLabel, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(btnSub, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                ],
              ),
            ),
          ),

          Column(
            children: [
              if (canOverride && busyByOther) ...[
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Listener(
                        onPointerDown: (_) => _handleOverridePress(),
                        onPointerUp: (_) => _handlePttRelease(),
                        onPointerCancel: (_) => _handlePttRelease(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(239, 68, 68, 0.25),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.redAccent),
                          ),
                          alignment: Alignment.center,
                          child: const Text('⚡ POTONG & BICARA (TAHAN)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.redAccent,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () => ApiService.instance.forceMute(widget.roomId).then((_) => _pollState()),
                        child: const Text('🔇 Mute', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1E2A),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.circle, size: 10, color: _audioReady ? const Color(0xFF10B981) : Colors.amber),
                        const SizedBox(width: 8),
                        Text(_audioStatus, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                    const Text('🔒 Anti-SS Aktif', style: TextStyle(fontSize: 11, color: Color(0xFF6EE7B7))),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMembersList() {
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _members.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final m = _members[i];
        final speaking = m['is_speaking'] == true;
        final online = m['is_online'] == true;
        return ListTile(
          tileColor: speaking ? const Color.fromRGBO(16, 185, 129, 0.16) : const Color(0xFF1A1E2A),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: speaking ? const Color(0xFF10B981) : Colors.white12),
          ),
          leading: Text('#${m['position']}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
          title: Text('${m['display_name']} ${speaking ? "🎙️" : ""}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
          subtitle: Text(
            '@${m['username']}${!online ? " • ⚠️ Reconnecting" : ""}',
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        );
      },
    );
  }

  Widget _buildQueueList() {
    if (_queue.isEmpty) {
      return const Center(child: Text('Belum ada antrean bicara.', style: TextStyle(color: Colors.grey)));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _queue.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final q = _queue[i];
        return ListTile(
          tileColor: const Color(0xFF1A1E2A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          leading: Text('#${q['position']}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.amber)),
          title: Text((q['display_name'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
        );
      },
    );
  }
}
