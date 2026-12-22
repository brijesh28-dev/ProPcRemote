import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/models/saved_pc_profile.dart';
import 'package:remote_app/data/transport/wol_service.dart';

void main() {
  test('WolService builds standard 102-byte magic packet and rejects invalid MAC', () {
    final packet = WolService.buildMagicPacket('aa:bb:cc:dd:ee:ff');
    expect(packet.length, 102);
    expect(packet.sublist(0, 6), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
    expect(packet.sublist(6, 12), [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]);
    expect(packet.sublist(96, 102), [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]);

    final dashPacket = WolService.buildMagicPacket('11-22-33-44-55-66');
    expect(dashPacket.sublist(6, 12), [0x11, 0x22, 0x33, 0x44, 0x55, 0x66]);

    expect(() => WolService.buildMagicPacket('not-a-mac'), throwsFormatException);
    expect(() => WolService.buildMagicPacket('AA:BB:CC'), throwsFormatException);
  });

  test('SavedPcProfile round-trips list through JSON', () {
    final profiles = [
      const SavedPcProfile(
        pcIdPubB64: 'pub1',
        name: 'Workstation',
        hosts: ['192.168.1.10', '10.0.0.5'],
        port: 45556,
        macAddress: 'AA:BB:CC:DD:EE:FF',
        lastSeenMs: 123456,
      ),
      const SavedPcProfile(
        pcIdPubB64: 'pub2',
        name: 'HTPC',
        hosts: ['192.168.1.25'],
      ),
    ];

    final encoded = SavedPcProfile.encodeList(profiles);
    final decoded = SavedPcProfile.decodeList(encoded);
    expect(decoded, profiles);
    expect(decoded.first.primaryHost, '192.168.1.10');
  });
}
