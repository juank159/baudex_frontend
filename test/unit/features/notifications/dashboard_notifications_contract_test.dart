// Contrato de GET /dashboard/notifications y PATCH /notifications/:id/read
// con las respuestas REALES del servidor nuevo (avisos de la tabla
// `notifications`: ids UUID, campo `status`, lista posiblemente vacía y
// meta.totalPages=0). JSON crudo tal como llega por HTTP (envuelto dos veces).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:baudex_desktop/features/dashboard/domain/entities/smart_notification.dart';
import 'package:baudex_desktop/features/notifications/data/models/notification_model.dart';
import 'package:baudex_desktop/features/notifications/data/models/notification_response_model.dart';

const _nueva =
    '{"success": true, "data": {"success": true, "data": {"data": {"notifications": [{"id": "42d4ef78-4d04-4ae1-b369-b4674129410d", "title": "Stock bajo: MUESTRA 22DD70", "message": "El producto tiene 4 unidades (minimo: 5).", "type": "warning", "isRead": false, "createdAt": "2026-12-05T06:19:33.811Z", "priority": "medium", "status": "pending"}], "unreadCount": 1}}, "meta": {"page": 1, "limit": 10, "totalItems": 1, "totalPages": 1, "unreadCount": 1}, "timestamp": "2026-12-05T06:19:35.883Z"}, "timestamp": "2026-12-05T06:19:35.883Z"}';

const _leida =
    '{"success": true, "data": {"success": true, "data": {"data": {"notifications": [{"id": "42d4ef78-4d04-4ae1-b369-b4674129410d", "title": "x", "message": "y", "type": "alert", "isRead": true, "createdAt": "2026-12-05T06:19:33.811Z", "priority": "high", "status": "read"}], "unreadCount": 0}}, "meta": {"page": 1, "limit": 10, "totalItems": 1, "totalPages": 1, "unreadCount": 0}}}';

const _vacia =
    '{"success": true, "data": {"success": true, "data": {"data": {"notifications": [], "unreadCount": 0}}, "meta": {"page": 1, "limit": 10, "totalItems": 0, "totalPages": 0, "unreadCount": 0}, "timestamp": "2026-12-05T06:19:36.109Z"}, "timestamp": "2026-12-05T06:19:36.109Z"}';

const _patch =
    '{"success": true, "data": {"id": "42d4ef78-4d04-4ae1-b369-b4674129410d", "organizationId": "2dac9a55-3696-4f45-8358-08f9206bbb8b", "userId": "18b5f97c-b954-4a8f-9a3d-eae937ebbdd1", "type": "low_stock", "severity": "warning", "title": "Stock bajo: MUESTRA 22DD70", "message": "m", "metadata": {"quantity": 4, "actionUrl": "/products/e9d02b2d", "productId": "e9d02b2d", "actionLabel": "Ver Producto", "productName": "MUESTRA 22DD70"}, "isRead": true, "readAt": "2026-12-05T06:19:36.100Z", "emailed": false, "emailedAt": null, "expiresAt": null, "createdAt": "2026-12-05T06:19:33.811Z", "updatedAt": "2026-12-05T06:19:36.102Z", "deletedAt": null}, "timestamp": "2026-12-05T06:19:36.103Z"}';

Map<String, dynamic> _j(String s) => jsonDecode(s) as Map<String, dynamic>;

/// Mismo desenvolvimiento que DashboardController.loadAdvancedNotifications.
List<dynamic>? _panelList(Map<String, dynamic> raw) {
  dynamic d = raw;
  for (var i = 0; i < 3; i++) {
    if (d is Map<String, dynamic> && d.containsKey('data')) d = d['data'];
  }
  return d is Map<String, dynamic> ? d['notifications'] as List? : null;
}

void main() {
  group('NotificationResponseModel (pantalla Notificaciones / descarga)', () {
    test('respuesta nueva con un aviso UUID', () {
      final r = NotificationResponseModel.fromJson(_j(_nueva));
      expect(r.data, hasLength(1));
      expect(r.data.first.id, '42d4ef78-4d04-4ae1-b369-b4674129410d');
      expect(r.data.first.isRead, isFalse);
      expect(r.meta.hasNextPage, isFalse);
    });

    test('status read gana sobre isRead', () {
      final r = NotificationResponseModel.fromJson(_j(_leida));
      expect(r.data.first.isRead, isTrue);
    });

    test('lista vacía y totalPages=0 no revientan ni piden otra página', () {
      final r = NotificationResponseModel.fromJson(_j(_vacia));
      expect(r.data, isEmpty);
      expect(r.meta.hasNextPage, isFalse);
    });
  });

  group('SmartNotification (panel del tablero)', () {
    test('aviso nuevo: pendiente, tipo desconocido cae a valor por defecto', () {
      final list = _panelList(_j(_nueva))!;
      final n = SmartNotification.fromJson(list.first as Map<String, dynamic>);
      expect(n.id, '42d4ef78-4d04-4ae1-b369-b4674129410d');
      expect(n.isUnread, isTrue);
      // 'warning' no existe en el enum: queda como paymentReceived.
      expect(n.type, NotificationType.paymentReceived);
      expect(n.priority, NotificationPriority.medium);
    });

    test('status read se refleja como leído', () {
      final list = _panelList(_j(_leida))!;
      final n = SmartNotification.fromJson(list.first as Map<String, dynamic>);
      expect(n.isRead, isTrue);
      expect(n.priority, NotificationPriority.high);
    });

    test('lista vacía', () {
      expect(_panelList(_j(_vacia)), isEmpty);
    });
  });

  test('PATCH /notifications/:id/read: data parsea a leído', () {
    final raw = _j(_patch);
    expect(raw['success'], isTrue);
    final m = NotificationModel.fromJson(raw['data'] as Map<String, dynamic>);
    expect(m.id, '42d4ef78-4d04-4ae1-b369-b4674129410d');
    expect(m.isRead, isTrue);
  });
}
