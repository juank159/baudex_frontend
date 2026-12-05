// lib/features/invoices/data/datasources/invoice_remote_datasource.dart
import 'package:dio/dio.dart';
import '../../../../app/core/network/api_interceptor.dart';
import '../../../../app/core/network/dio_client.dart';
import '../../../../app/core/errors/exceptions.dart';
import '../../../../app/core/utils/tolerant_json.dart';
import '../../domain/repositories/invoice_repository.dart';

// Imports específicos para evitar conflictos
import '../models/invoice_model.dart';
import '../models/invoice_stats_model.dart';
import '../models/invoice_response_models.dart';
import '../models/create_invoice_request_model.dart';
import '../models/update_invoice_request_model.dart';
import '../models/add_payment_request_model.dart';
import '../models/invoice_query_models.dart';
import '../models/invoice_payment_model.dart';
import '../models/multi_payment_result_model.dart';

/// Contrato para el datasource remoto de facturas
abstract class InvoiceRemoteDataSource {
  Future<InvoiceResponseModel> getInvoices(InvoiceQueryParams params);
  Future<InvoiceModel> getInvoiceById(String id);
  Future<InvoiceModel> getInvoiceByNumber(String number);
  Future<List<InvoiceModel>> getOverdueInvoices();
  Future<InvoiceStatsModel> getInvoiceStats();
  Future<List<InvoiceModel>> getInvoicesByCustomer(String customerId);
  Future<List<InvoiceModel>> searchInvoices(String searchTerm);
  Future<InvoiceModel> createInvoice(CreateInvoiceRequestModel request);
  Future<InvoiceModel> updateInvoice(
    String id,
    UpdateInvoiceRequestModel request,
  );
  Future<InvoiceModel> confirmInvoice(String id);
  Future<InvoiceModel> cancelInvoice(String id);
  Future<InvoiceModel> addPayment(String id, AddPaymentRequestModel request);
  Future<MultiPaymentResultModel> addMultiplePayments(
    String id,
    AddMultiplePaymentsRequestModel request,
  );
  Future<List<InvoicePaymentModel>> getInvoicePayments(String id);
  Future<InvoiceModel> removePayment(String invoiceId, String paymentId);
  Future<void> deleteInvoice(String id);

  /// ✅ NUEVO: Descargar PDF de factura
  Future<List<int>> downloadInvoicePdf(String id);

  /// Aplicar saldo a favor del cliente a una factura
  /// [invoiceId] - ID de la factura
  /// [amount] - Monto a aplicar (opcional, si no se especifica usa todo el disponible)
  Future<ApplyBalanceResultModel> applyClientBalance(String invoiceId, {double? amount});
}

/// Modelo para el resultado de aplicar saldo a favor
class ApplyBalanceResultModel {
  final InvoiceModel invoice;
  final double balanceUsed;
  final double remainingBalance;
  final double remainingDebt;

  const ApplyBalanceResultModel({
    required this.invoice,
    required this.balanceUsed,
    required this.remainingBalance,
    required this.remainingDebt,
  });

  /// Acepta la respuesta tal como llega del servidor (`{success, data:{...}}`)
  /// o ya desenvuelta (`{invoice, balanceUsed, ...}`).
  factory ApplyBalanceResultModel.fromJson(Map<String, dynamic> raw) {
    final json = unwrapResultBody(raw, 'invoice');
    return ApplyBalanceResultModel(
      invoice: InvoiceModel.fromJson(json['invoice'] as Map<String, dynamic>),
      balanceUsed: (json['balanceUsed'] as num?)?.toDouble() ?? 0,
      remainingBalance: (json['remainingBalance'] as num?)?.toDouble() ?? 0,
      remainingDebt: (json['remainingDebt'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// Implementación del datasource remoto usando Dio
class InvoiceRemoteDataSourceImpl implements InvoiceRemoteDataSource {
  final DioClient dioClient;

  const InvoiceRemoteDataSourceImpl({required this.dioClient});

  // ==================== READ OPERATIONS ====================

  @override
  Future<InvoiceResponseModel> getInvoices(InvoiceQueryParams params) async {
    try {

      final queryParams = InvoiceQueryParamsModel.fromDomainParams(
        page: params.page,
        limit: params.limit,
        search: params.search,
        status: params.status,
        paymentMethod: params.paymentMethod,
        customerId: params.customerId,
        createdById: params.createdById,
        bankAccountId: params.bankAccountId,
        bankAccountName: params.bankAccountName,
        startDate: params.startDate,
        endDate: params.endDate,
        minAmount: params.minAmount,
        maxAmount: params.maxAmount,
        sortBy: params.sortBy,
        sortOrder: params.sortOrder,
      );

      final response = await dioClient.get(
        '/invoices',
        queryParameters: queryParams.toQueryParameters(),
      );

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return InvoiceResponseModel.fromJson({
            'data': responseData['data'],
            'meta': responseData['meta'] ?? {},
          });
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al obtener facturas: $e');
    }
  }

  @override
  Future<InvoiceModel> getInvoiceById(String id) async {
    try {

      final response = await dioClient.get('/invoices/$id');

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return InvoiceModel.fromJson(responseData['data']);
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al obtener factura: $e');
    }
  }

  @override
  Future<InvoiceModel> getInvoiceByNumber(String number) async {
    try {

      final response = await dioClient.get('/invoices/number/$number');

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return InvoiceModel.fromJson(responseData['data']);
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException(
        'Error inesperado al obtener factura por número: $e',
      );
    }
  }

  @override
  Future<List<InvoiceModel>> getOverdueInvoices() async {
    try {

      final response = await dioClient.get('/invoices/overdue');

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return (responseData['data'] as List)
              .map(
                (json) => InvoiceModel.fromJson(json as Map<String, dynamic>),
              )
              .toList();
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException(
        'Error inesperado al obtener facturas vencidas: $e',
      );
    }
  }

  @override
  Future<InvoiceStatsModel> getInvoiceStats() async {
    try {

      final response = await dioClient.get('/invoices/stats');

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData != null && responseData is Map<String, dynamic>) {
          if (responseData['success'] == true && responseData['data'] != null) {
            var statsData = responseData['data'];

            // Manejar posible doble wrapping del backend
            if (statsData is Map<String, dynamic> &&
                statsData.containsKey('success') &&
                statsData.containsKey('data') &&
                statsData['data'] is Map<String, dynamic>) {
              statsData = statsData['data'] as Map<String, dynamic>;
            }

            final model = InvoiceStatsModel.fromJson(statsData);

            if (!model.isValid) {
              throw ServerException('Datos de estadísticas inválidos');
            }

            return model;
          }
        }

        throw ServerException('Respuesta inválida del servidor');
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al obtener estadísticas: $e');
    }
  }

  @override
  Future<List<InvoiceModel>> getInvoicesByCustomer(String customerId) async {
    try {

      final response = await dioClient.get(
        '/invoices',
        queryParameters: {
          'customerId': customerId,
          'limit': 100, // Obtener más facturas para el cliente
        },
      );

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return (responseData['data'] as List)
              .map(
                (json) => InvoiceModel.fromJson(json as Map<String, dynamic>),
              )
              .toList();
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException(
        'Error inesperado al obtener facturas del cliente: $e',
      );
    }
  }

  @override
  Future<List<InvoiceModel>> searchInvoices(String searchTerm) async {
    try {

      final searchParams = InvoiceSearchParamsModel(searchTerm: searchTerm);

      final response = await dioClient.get(
        '/invoices',
        queryParameters: searchParams.toQueryParameters(),
      );

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return (responseData['data'] as List)
              .map(
                (json) => InvoiceModel.fromJson(json as Map<String, dynamic>),
              )
              .toList();
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al buscar facturas: $e');
    }
  }

  // ==================== WRITE OPERATIONS ====================

  @override
  Future<InvoiceModel> createInvoice(CreateInvoiceRequestModel request) async {
    try {

      // Validar request antes de enviar
      if (!request.isValid) {
        throw ServerException('Datos de factura inválidos');
      }

      // El cajero espera esta respuesta: con internet malo no se esperan
      // 60 s (el tiempo general); pasado este tiempo la venta se guarda en
      // el equipo y sube después con la MISMA clave de idempotencia (el
      // servidor no la crea dos veces si este intento sí llegó).
      final response = await dioClient.post(
        '/invoices',
        data: request.toJson(),
        options: Options(
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
          extra: {ApiInterceptor.connectTimeoutExtra: const Duration(seconds: 6)},
        ),
      );

      if (response.statusCode == 201 || response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          // Enriquecer datos si es necesario
          final invoiceData = responseData['data'] as Map<String, dynamic>;
          final enrichedData = _enrichInvoiceData(invoiceData);

          return InvoiceModel.fromJson(enrichedData);
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      // 🔒 CRITICAL FIX: Check if it's a ServerException and preserve statusCode
      if (e is ServerException) {
        rethrow; // Re-throw with original statusCode
      }
      throw ServerException('Error inesperado al crear factura: $e');
    }
  }

  @override
  Future<InvoiceModel> updateInvoice(
    String id,
    UpdateInvoiceRequestModel request,
  ) async {
    try {

      // Validar que hay algo que actualizar
      if (!request.hasUpdates) {
        throw ServerException('No hay datos para actualizar');
      }

      if (!request.isValid) {
        throw ServerException('Datos de actualización inválidos');
      }

      final response = await dioClient.patch(
        '/invoices/$id',
        data: request.toJson(),
      );

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return InvoiceModel.fromJson(responseData['data']);
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      // 🔒 CRITICAL FIX: Check if it's a ServerException and preserve statusCode
      if (e is ServerException) {
        rethrow; // Re-throw with original statusCode
      }
      throw ServerException('Error inesperado al actualizar factura: $e');
    }
  }

  @override
  Future<InvoiceModel> confirmInvoice(String id) async {
    try {

      final response = await dioClient.post('/invoices/$id/confirm');

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return InvoiceModel.fromJson(responseData['data']);
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al confirmar factura: $e');
    }
  }

  @override
  Future<InvoiceModel> cancelInvoice(String id) async {
    try {

      final response = await dioClient.post('/invoices/$id/cancel');

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return InvoiceModel.fromJson(responseData['data']);
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al cancelar factura: $e');
    }
  }

  @override
  Future<InvoiceModel> addPayment(
    String id,
    AddPaymentRequestModel request,
  ) async {
    try {

      // Validar request de pago
      if (!request.isValid) {
        throw ServerException('Datos de pago inválidos');
      }

      final response = await dioClient.post(
        '/invoices/$id/payments',
        data: request.toJson(),
      );

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData['success'] == true && responseData['data'] != null) {
          return InvoiceModel.fromJson(responseData['data']);
        } else {
          throw ServerException('Respuesta inválida del servidor');
        }
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      // 🔒 CRITICAL FIX: Check if it's a ServerException and preserve statusCode
      if (e is ServerException) {
        rethrow; // Re-throw with original statusCode
      }
      throw ServerException('Error inesperado al agregar pago: $e');
    }
  }

  @override
  Future<MultiPaymentResultModel> addMultiplePayments(
    String id,
    AddMultiplePaymentsRequestModel request,
  ) async {
    try {

      if (!request.isValid) {
        throw ServerException('Datos de pagos inválidos');
      }

      final response = await dioClient.post(
        '/invoices/$id/payments/multiple',
        data: request.toJson(),
      );

      if (response.statusCode == 200) {
        final responseData = response.data;
        return MultiPaymentResultModel.fromJson(responseData);
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      if (e is ServerException) rethrow;
      throw ServerException('Error inesperado al agregar pagos múltiples: $e');
    }
  }

  @override
  Future<List<InvoicePaymentModel>> getInvoicePayments(String id) async {
    try {

      final response = await dioClient.get('/invoices/$id/payments');

      if (response.statusCode == 200) {
        final List<dynamic> data = response.data is List
            ? response.data
            : (response.data['data'] ?? []);
        return data
            .map((json) => InvoicePaymentModel.fromJson(json as Map<String, dynamic>))
            .toList();
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      if (e is ServerException) rethrow;
      throw ServerException('Error inesperado al obtener pagos: $e');
    }
  }

  @override
  Future<InvoiceModel> removePayment(String invoiceId, String paymentId) async {
    try {

      final response = await dioClient.delete(
        '/invoices/$invoiceId/payments/$paymentId',
      );

      if (response.statusCode == 200) {
        final responseData = response.data;
        if (responseData is Map<String, dynamic>) {
          // El servidor la envuelve en {success, data}.
          return InvoiceModel.fromJson(unwrapResultBody(responseData, 'id'));
        }
        throw ServerException('Respuesta inválida del servidor');
      } else {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      if (e is ServerException) rethrow;
      throw ServerException('Error inesperado al eliminar pago: $e');
    }
  }

  @override
  Future<void> deleteInvoice(String id) async {
    try {

      final response = await dioClient.delete('/invoices/$id');

      if (response.statusCode != 200 && response.statusCode != 204) {
        throw _handleErrorResponse(response);
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al eliminar factura: $e');
    }
  }

  // ==================== HELPER METHODS ====================

  /// Enriquecer datos de factura si faltan campos requeridos
  Map<String, dynamic> _enrichInvoiceData(Map<String, dynamic> invoiceData) {
    final enrichedData = Map<String, dynamic>.from(invoiceData);

    // Asegurar campos de fecha
    if (!enrichedData.containsKey('createdAt') ||
        enrichedData['createdAt'] == null) {
      enrichedData['createdAt'] = DateTime.now().toIso8601String();
    }
    if (!enrichedData.containsKey('updatedAt') ||
        enrichedData['updatedAt'] == null) {
      enrichedData['updatedAt'] = DateTime.now().toIso8601String();
    }

    // Enriquecer items si es necesario
    if (enrichedData['items'] != null && enrichedData['items'] is List) {
      final items = enrichedData['items'] as List;
      for (int i = 0; i < items.length; i++) {
        if (items[i] is Map<String, dynamic>) {
          final itemMap = items[i] as Map<String, dynamic>;
          if (!itemMap.containsKey('invoiceId') ||
              itemMap['invoiceId'] == null) {
            itemMap['invoiceId'] = enrichedData['id'];
          }
          if (!itemMap.containsKey('createdAt') ||
              itemMap['createdAt'] == null) {
            itemMap['createdAt'] = DateTime.now().toIso8601String();
          }
          if (!itemMap.containsKey('updatedAt') ||
              itemMap['updatedAt'] == null) {
            itemMap['updatedAt'] = DateTime.now().toIso8601String();
          }
        }
      }
    }

    return enrichedData;
  }

  // ==================== ERROR HANDLING ====================

  /// Manejar errores de respuesta HTTP
  ServerException _handleErrorResponse(Response response) {
    try {
      final errorData = response.data;
      final message = errorData['message'] ?? 'Error del servidor';
      return ServerException(message, statusCode: response.statusCode);
    } catch (e) {
      return ServerException(
        'Error del servidor: ${response.statusMessage}',
        statusCode: response.statusCode,
      );
    }
  }

  /// Manejar excepciones de Dio
  Exception _handleDioException(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const ConnectionException('Tiempo de conexión agotado');

      case DioExceptionType.badResponse:
        if (e.response != null) {
          return _handleErrorResponse(e.response!);
        }
        return const ServerException('Respuesta inválida del servidor');

      case DioExceptionType.cancel:
        return const ServerException('Solicitud cancelada');

      case DioExceptionType.unknown:
        if (e.message?.contains('SocketException') == true) {
          return const ConnectionException('Sin conexión a internet');
        }
        return ServerException('Error de conexión: ${e.message}');

      default:
        return ServerException('Error desconocido: ${e.message}');
    }
  }

  /// ✅ NUEVO: Descargar PDF de factura
  @override
  Future<List<int>> downloadInvoicePdf(String id) async {
    try {

      final response = await dioClient.get(
        '/invoices/$id/pdf',
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Accept': 'application/pdf'},
        ),
      );

      if (response.statusCode == 200) {
        return response.data as List<int>;
      } else {
        throw ServerException(
          'Error al descargar PDF',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al descargar PDF: $e');
    }
  }

  /// Aplicar saldo a favor del cliente a una factura
  @override
  Future<ApplyBalanceResultModel> applyClientBalance(String invoiceId, {double? amount}) async {
    try {

      final body = <String, dynamic>{};
      if (amount != null) {
        body['amount'] = amount;
      }

      final response = await dioClient.post(
        '/invoices/$invoiceId/apply-balance',
        data: body,
      );

      if (response.statusCode == 200) {
        return ApplyBalanceResultModel.fromJson(response.data as Map<String, dynamic>);
      } else {
        throw ServerException(
          'Error al aplicar saldo a favor',
          statusCode: response.statusCode,
        );
      }
    } on DioException catch (e) {
      throw _handleDioException(e);
    } on AppException {
      // Ya viene tipado por el cliente HTTP (sin conexión, tiempo agotado,
      // rechazo con el mensaje del servidor): se pasa tal cual.
      rethrow;
    } catch (e) {
      throw ServerException('Error inesperado al aplicar saldo: $e');
    }
  }
}
