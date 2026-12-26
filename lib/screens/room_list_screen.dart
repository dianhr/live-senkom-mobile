import 'package:flutter/material.dart';
import '../services/api_service.dart';
import 'login_screen.dart';
import 'room_screen.dart';

class RoomListScreen extends StatefulWidget {
  const RoomListScreen({super.key});

  @override
  State<RoomListScreen> createState() => _RoomListScreenState();
}

class _RoomListScreenState extends State<RoomListScreen> {
  List<Map<String, dynamic>> _rooms = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadRooms();
  }

  Future<void> _loadRooms() async {
    setState(() => _loading = true);
    try {
      final list = await ApiService.instance.getRooms();
      if (mounted) setState(() => _rooms = list);
    } catch (e) {
      if (e is ApiException && (e.statusCode == 401 || e.statusCode == 403)) {
        _logout();
        return;
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _logout() async {
    await ApiService.instance.logout();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  Future<void> _joinRoom(Map<String, dynamic> room, {String pin = ''}) async {
    final roomId = (room['id'] as num).toInt();
    try {
      await ApiService.instance.joinRoom(roomId, pin: pin);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => RoomScreen(roomId: roomId, initialRoomName: (room['name'] ?? 'Room').toString())),
      );
      _loadRooms();
    } catch (e) {
      if (e is ApiException && e.data != null && e.data!['pin_required'] == true) {
        _showPinDialog(room, errorMsg: pin.isNotEmpty ? e.message : null);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  void _showPinDialog(Map<String, dynamic> room, {String? errorMsg}) {
    final pinCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1E2A),
        title: Text('🔒 PIN Room: ${room['name']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: pinCtrl,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Masukkan PIN Room',
                border: OutlineInputBorder(),
              ),
            ),
            if (errorMsg != null) ...[
              const SizedBox(height: 8),
              Text(errorMsg, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          ElevatedButton(
            onPressed: () {
              final pin = pinCtrl.text.trim();
              Navigator.pop(ctx);
              _joinRoom(room, pin: pin);
            },
            child: const Text('Masuk'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = ApiService.instance.currentUser;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Image.asset('assets/senkom.png', width: 28, height: 28),
            const SizedBox(width: 10),
            const Text('Live Senkom', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadRooms, tooltip: 'Muat ulang'),
          IconButton(icon: const Icon(Icons.logout), onPressed: _logout, tooltip: 'Logout'),
        ],
      ),
      body: Column(
        children: [
          if (user != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: const Color(0xFF141720),
              child: Text(
                'Login sebagai: ${user['display_name']} (@${user['username']})',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _loadRooms,
                    child: ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: _rooms.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, idx) {
                        final r = _rooms[idx];
                        final hasPin = r['has_pin'] == true;
                        final activeSpk = r['has_active_speaker'] == true;
                        return ListTile(
                          tileColor: const Color(0xFF1A1E2A),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(color: Colors.white12),
                          ),
                          leading: CircleAvatar(
                            backgroundColor: activeSpk ? const Color(0xFF10B981) : const Color(0xFF232838),
                            child: Icon(hasPin ? Icons.lock : Icons.volume_up, color: Colors.white, size: 20),
                          ),
                          title: Text((r['name'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text(
                            '${r['online_count']}/${r['member_count']} anggota • ${(r['max_speak_seconds'] ?? 0) > 0 ? "Maks ${r['max_speak_seconds']} dtk" : "Durasi bebas"}',
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _joinRoom(r),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
