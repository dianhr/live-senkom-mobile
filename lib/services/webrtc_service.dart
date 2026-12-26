import 'dart:async';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'api_service.dart';

class _PeerEntry {
  final RTCPeerConnection pc;
  final List<RTCIceCandidate> pendingCandidates = [];
  final List<MediaStreamTrack> remoteAudioTracks = [];

  _PeerEntry(this.pc);
}

class NativeWebRtcService {
  final void Function(String status, bool ready) onStatusChange;

  MediaStream? _localStream;
  int? _roomId;
  int? _myUserId;
  int? _activeSpeakerId;
  bool _micEnabled = false;
  bool _hasMic = false;
  final Map<int, _PeerEntry> _peers = {};

  static const Map<String, dynamic> _rtcConfig = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
      {'urls': 'stun:stun2.l.google.com:19302'},
      {'urls': 'stun:stun.cloudflare.com:3478'},
    ],
    'sdpSemantics': 'unified-plan',
  };

  NativeWebRtcService({required this.onStatusChange});

  Future<bool> init(int roomId, int myUserId) async {
    await destroy();
    _roomId = roomId;
    _myUserId = myUserId;
    onStatusChange('Meminta izin mikrofon...', false);

    final micPerm = await Permission.microphone.request();
    if (!micPerm.isGranted) {
      _hasMic = false;
      onStatusChange('Mode Dengar Saja (Izin mic ditolak)', false);
      return false;
    }

    try {
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
      try {
        await Helper.setSpeakerphoneOn(true);
      } catch (_) {}
      _hasMic = true;
      setMicEnabled(false);
      _reportStatus();
      return true;
    } catch (_) {
      _hasMic = false;
      onStatusChange('Mode Dengar Saja (Mic tidak tersedia)', false);
      return false;
    }
  }

  void setMicEnabled(bool enabled) {
    _micEnabled = enabled;
    if (_localStream != null) {
      for (final track in _localStream!.getAudioTracks()) {
        track.enabled = _micEnabled;
      }
    }
  }

  void setActiveSpeaker(int? speakerUserId) {
    _activeSpeakerId = speakerUserId;
    for (final entry in _peers.entries) {
      final shouldHear = entry.key == _activeSpeakerId;
      for (final track in entry.value.remoteAudioTracks) {
        track.enabled = shouldHear;
      }
    }
  }

  Future<void> syncPeers(List<int> onlineMemberIds) async {
    if (_roomId == null || _myUserId == null) return;
    final onlineSet = onlineMemberIds.where((id) => id != _myUserId).toSet();

    for (final peerId in _peers.keys.toList()) {
      if (!onlineSet.contains(peerId)) {
        await _closePeer(peerId);
      }
    }

    for (final peerId in onlineSet) {
      if (!_peers.containsKey(peerId)) {
        final initiate = _myUserId! < peerId;
        await _createPeer(peerId, initiate);
      }
    }
    _reportStatus();
  }

  Future<void> handleSignal(Map<String, dynamic> signal) async {
    final peerId = (signal['from_user_id'] as num).toInt();
    final type = (signal['signal_type'] ?? '').toString();
    final payload = signal['payload'];

    if (type == 'bye') {
      await _closePeer(peerId);
      _reportStatus();
      return;
    }

    var entry = _peers[peerId];
    entry ??= await _createPeer(peerId, false);
    final pc = entry.pc;

    try {
      if (type == 'offer' && payload is Map) {
        final desc = RTCSessionDescription(
          payload['sdp']?.toString(),
          payload['type']?.toString() ?? 'offer',
        );
        await pc.setRemoteDescription(desc);
        await _flushCandidates(entry);

        final answer = await pc.createAnswer();
        final optSdp = _optimizeOpusSdp(answer.sdp);
        final fixedAnswer = RTCSessionDescription(optSdp, answer.type);
        await pc.setLocalDescription(fixedAnswer);
        await ApiService.instance.sendSignal(
          _roomId!,
          peerId,
          'answer',
          {'type': fixedAnswer.type, 'sdp': fixedAnswer.sdp},
        );
      } else if (type == 'answer' && payload is Map) {
        final desc = RTCSessionDescription(
          payload['sdp']?.toString(),
          payload['type']?.toString() ?? 'answer',
        );
        await pc.setRemoteDescription(desc);
        await _flushCandidates(entry);
      } else if (type == 'ice' && payload is Map) {
        final cand = RTCIceCandidate(
          payload['candidate']?.toString(),
          payload['sdpMid']?.toString(),
          (payload['sdpMLineIndex'] as num?)?.toInt(),
        );
        final remoteDesc = await pc.getRemoteDescription();
        if (remoteDesc != null) {
          await pc.addCandidate(cand);
        } else {
          entry.pendingCandidates.add(cand);
        }
      }
    } catch (_) {}
  }

  Future<void> _flushCandidates(_PeerEntry entry) async {
    if (entry.pendingCandidates.isEmpty) return;
    final copy = List<RTCIceCandidate>.from(entry.pendingCandidates);
    entry.pendingCandidates.clear();
    for (final c in copy) {
      try {
        await entry.pc.addCandidate(c);
      } catch (_) {}
    }
  }

  Future<_PeerEntry> _createPeer(int peerId, bool initiateOffer) async {
    final pc = await createPeerConnection(_rtcConfig);
    final entry = _PeerEntry(pc);
    _peers[peerId] = entry;

    if (_localStream != null) {
      for (final track in _localStream!.getAudioTracks()) {
        await pc.addTrack(track, _localStream!);
      }
    }

    pc.onIceCandidate = (RTCIceCandidate cand) {
      if (cand.candidate != null && _roomId != null) {
        ApiService.instance.sendSignal(_roomId!, peerId, 'ice', {
          'candidate': cand.candidate,
          'sdpMid': cand.sdpMid,
          'sdpMLineIndex': cand.sdpMLineIndex,
        }).catchError((_) {});
      }
    };

    pc.onTrack = (RTCTrackEvent event) {
      if (event.track.kind == 'audio') {
        entry.remoteAudioTracks.add(event.track);
        event.track.enabled = (peerId == _activeSpeakerId);
      }
    };

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      _reportStatus();
      if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _closePeer(peerId);
      }
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      _reportStatus();
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _closePeer(peerId);
      }
    };

    if (initiateOffer && _roomId != null) {
      try {
        final offer = await pc.createOffer({'offerToReceiveAudio': true});
        final optSdp = _optimizeOpusSdp(offer.sdp);
        final fixedOffer = RTCSessionDescription(optSdp, offer.type);
        await pc.setLocalDescription(fixedOffer);
        await ApiService.instance.sendSignal(
          _roomId!,
          peerId,
          'offer',
          {'type': fixedOffer.type, 'sdp': fixedOffer.sdp},
        );
      } catch (_) {}
    }

    return entry;
  }

  String? _optimizeOpusSdp(String? sdp) {
    if (sdp == null) return null;
    final match = RegExp(r'a=rtpmap:(\d+)\s+opus/48000', caseSensitive: false).firstMatch(sdp);
    if (match == null) return sdp;
    final pt = match.group(1)!;
    const extra = 'maxaveragebitrate=24000;usedtx=1;useinbandfec=1;stereo=0;sprop-stereo=0;ptime=20';
    final fmtpRe = RegExp('a=fmtp:$pt[^\\r\\n]*', caseSensitive: false);
    if (fmtpRe.hasMatch(sdp)) {
      return sdp.replaceFirstMapped(fmtpRe, (m) {
        final line = m.group(0)!
            .replaceAll(RegExp(r';?\s*maxaveragebitrate=\d+', caseSensitive: false), '')
            .replaceAll(RegExp(r';?\s*usedtx=\d+', caseSensitive: false), '')
            .replaceAll(RegExp(r';?\s*stereo=\d+', caseSensitive: false), '');
        return '$line;$extra';
      });
    }
    return sdp;
  }

  void _reportStatus() {
    final total = _peers.length;
    var connected = 0;
    for (final e in _peers.values) {
      final st = e.pc.connectionState;
      final ice = e.pc.iceConnectionState;
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected ||
          ice == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          ice == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        connected++;
      }
    }
    if (!_hasMic) {
      onStatusChange(total > 0 ? 'Mode Dengar ($connected/$total)' : 'Mode Dengar Saja', connected > 0);
      return;
    }
    if (total == 0) {
      onStatusChange('Audio WebRTC Siap', true);
    } else if (connected == total) {
      onStatusChange('Audio Terhubung ($connected/$total peer)', true);
    } else {
      onStatusChange('Menghubungkan ($connected/$total peer)...', false);
    }
  }

  Future<void> _closePeer(int peerId) async {
    final entry = _peers.remove(peerId);
    if (entry == null) return;
    try {
      await entry.pc.close();
    } catch (_) {}
  }

  Future<void> destroy() async {
    final rid = _roomId;
    for (final peerId in _peers.keys.toList()) {
      if (rid != null) {
        ApiService.instance.sendSignal(rid, peerId, 'bye', {}).catchError((_) {});
      }
      await _closePeer(peerId);
    }
    if (_localStream != null) {
      for (final t in _localStream!.getTracks()) {
        await t.stop();
      }
      await _localStream!.dispose();
      _localStream = null;
    }
    _roomId = null;
    _activeSpeakerId = null;
    _micEnabled = false;
    _hasMic = false;
  }
}
