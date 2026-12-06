// lib/features/credit_notes/presentation/controllers/credit_note_list_controller.dart
import 'dart:async';
import 'package:baudex_desktop/app/core/utils/snackbar_policy.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import '../../../../app/core/models/pagination_meta.dart';
import '../../../../app/core/mixins/cache_first_mixin.dart';
import '../../../../app/core/mixins/sync_auto_refresh_mixin.dart';
import '../../../../app/core/utils/list_changes.dart';
import '../../domain/entities/credit_note.dart';
import '../../domain/usecases/get_credit_notes.dart';
import '../../domain/usecases/delete_credit_note.dart';
import '../../domain/usecases/confirm_credit_note.dart';
import '../../domain/usecases/cancel_credit_note.dart';
import '../../domain/usecases/download_credit_note_pdf.dart';
import '../../domain/repositories/credit_note_repository.dart';
import '../../../../app/core/errors/failures.dart';
import '../../../../app/core/errors/server_rejection.dart';
import '../../../../app/core/theme/futuristic_notifications.dart';
import 'package:dartz/dartz.dart';
import 'package:baudex_desktop/app/core/errors/automatic_work.dart';

class CreditNoteListController extends GetxController
    with CacheFirstMixin<CreditNote>, SyncAutoRefreshMixin {
  // Dependencies
  final GetCreditNotes _getCreditNotesUseCase;
  final DeleteCreditNote _deleteCreditNoteUseCase;
  final ConfirmCreditNote _confirmCreditNoteUseCase;
  final CancelCreditNote _cancelCreditNoteUseCase;
  final DownloadCreditNotePdf _downloadCreditNotePdfUseCase;

  CreditNoteListController({
    required GetCreditNotes getCreditNotesUseCase,
    required DeleteCreditNote deleteCreditNoteUseCase,
    required ConfirmCreditNote confirmCreditNoteUseCase,
    required CancelCreditNote cancelCreditNoteUseCase,
    required DownloadCreditNotePdf downloadCreditNotePdfUseCase,
  })  : _getCreditNotesUseCase = getCreditNotesUseCase,
        _deleteCreditNoteUseCase = deleteCreditNoteUseCase,
        _confirmCreditNoteUseCase = confirmCreditNoteUseCase,
        _cancelCreditNoteUseCase = cancelCreditNoteUseCase,
        _downloadCreditNotePdfUseCase = downloadCreditNotePdfUseCase;

  // ==================== OBSERVABLES ====================

  // Estados
  final _isLoading = false.obs;
  final _isLoadingMore = false.obs;
  final _isRefreshing = false.obs;

  // Datos
  final _creditNotes = <CreditNote>[].obs;
  final _paginationMeta = Rxn<PaginationMeta>();

  // Filtros y búsqueda
  final _searchQuery = ''.obs;
  final _selectedStatus = Rxn<CreditNoteStatus>();
  final _selectedType = Rxn<CreditNoteType>();
  final _selectedReason = Rxn<CreditNoteReason>();
  final _invoiceId = Rxn<String>();
  final _customerId = Rxn<String>();
  final _startDate = Rxn<DateTime>();
  final _endDate = Rxn<DateTime>();
  final _sortBy = 'createdAt'.obs;
  final _sortOrder = 'DESC'.obs;

  // Paginación
  final _currentPage = 1.obs;
  final _itemsPerPage = 20.obs;

  // Controllers
  final searchController = TextEditingController();
  final scrollController = ScrollController();

  // Timer para debounce de búsqueda
  Timer? _searchDebounceTimer;

  // ==================== GETTERS ====================

  bool get isLoading => _isLoading.value;
  bool get isLoadingMore => _isLoadingMore.value;
  bool get isRefreshing => _isRefreshing.value;
  bool get hasData => _creditNotes.isNotEmpty;
  bool get isEmpty => !isLoading && _creditNotes.isEmpty;

  List<CreditNote> get creditNotes => _creditNotes;
  PaginationMeta? get paginationMeta => _paginationMeta.value;

  String get searchQuery => _searchQuery.value;
  CreditNoteStatus? get selectedStatus => _selectedStatus.value;
  CreditNoteType? get selectedType => _selectedType.value;
  CreditNoteReason? get selectedReason => _selectedReason.value;
  String? get invoiceId => _invoiceId.value;
  String? get customerId => _customerId.value;
  DateTime? get startDate => _startDate.value;
  DateTime? get endDate => _endDate.value;

  int get currentPage => _currentPage.value;
  bool get hasNextPage => paginationMeta?.hasNextPage ?? false;
  bool get hasPreviousPage => paginationMeta?.hasPreviousPage ?? false;
  bool get hasFilters =>
      searchQuery.isNotEmpty ||
      selectedStatus != null ||
      selectedType != null ||
      selectedReason != null ||
      invoiceId != null ||
      customerId != null ||
      startDate != null ||
      endDate != null;

  // ==================== LIFECYCLE ====================

  @override
  void onInit() {
    super.onInit();
    _setupSearchListener();
    _setupScrollListener();
    setupSyncListener();
    loadCreditNotes();
  }

  @override
  Future<void> onSyncCompleted() async {
    invalidateCache();
    refreshInBackground(() => _fetchCreditNotes());
  }

  @override
  void onClose() {
    _searchDebounceTimer?.cancel();
    searchController.dispose();
    scrollController.dispose();
    super.onClose();
  }

  // ==================== SETUP ====================

  void _setupSearchListener() {
    searchController.addListener(() {
      _searchDebounceTimer?.cancel();
      _searchDebounceTimer = Timer(const Duration(milliseconds: 500), () {
        _searchQuery.value = searchController.text;
        _currentPage.value = 1;
        loadCreditNotes();
      });
    });
  }

  void _setupScrollListener() {
    scrollController.addListener(() {
      if (scrollController.position.pixels >=
              scrollController.position.maxScrollExtent * 0.8 &&
          !isLoadingMore &&
          hasNextPage) {
        loadMoreCreditNotes();
      }
    });
  }

  // ==================== DATA LOADING ====================

  Future<void> loadCreditNotes({bool showLoading = true, bool forceRefresh = false}) async {
    // Cache-first
    if (tryLoadFromCache(
      onHit: (items) { _creditNotes.value = List.from(items); },
      hasFilters: _hasActiveFilters(),
      isFirstPage: _currentPage.value == 1,
      isSearching: _searchQuery.value.isNotEmpty,
      forceRefresh: forceRefresh,
    )) {
      _isLoading.value = false;
      refreshInBackground(() => _fetchCreditNotes());
      return;
    }

    if (showLoading) _isLoading.value = true;

    try {
      await _fetchCreditNotes();
    } finally {
      _isLoading.value = false;
    }
  }

  QueryCreditNotesParams _queryParams(int page) => QueryCreditNotesParams(
        page: page,
        limit: _itemsPerPage.value,
        search: searchQuery.isNotEmpty ? searchQuery : null,
        status: selectedStatus,
        type: selectedType,
        reason: selectedReason,
        invoiceId: invoiceId,
        customerId: customerId,
        startDate: startDate,
        endDate: endDate,
        sortBy: _sortBy.value,
        sortOrder: _sortOrder.value,
      );

  int _removedSincePageOne = 0;

  /// ¿Cumple el filtro y la búsqueda que tiene la lista ahora?
  bool matchesActiveFilters(CreditNote n) {
    if (_selectedStatus.value != null && n.status != _selectedStatus.value) return false;
    if (_selectedType.value != null && n.type != _selectedType.value) return false;
    if (_selectedReason.value != null && n.reason != _selectedReason.value) return false;
    if (_invoiceId.value != null && n.invoiceId != _invoiceId.value) return false;
    if (_customerId.value != null && n.customerId != _customerId.value) return false;
    if (_startDate.value != null && n.date.isBefore(_startDate.value!)) return false;
    if (_endDate.value != null && n.date.isAfter(_endDate.value!)) return false;
    final q = _searchQuery.value.trim().toLowerCase();
    if (q.isNotEmpty &&
        !'${n.number} ${n.customerName}'.toLowerCase().contains(q)) {
      return false;
    }
    return true;
  }

  Future<void> _fetchCreditNotes() async {
    final result = await _getCreditNotesUseCase(_queryParams(_currentPage.value));

    result.fold(
      (failure) {
        replacePreviousSnackbar();
        if (!AutomaticWork.swallow('Error', failure.message)) Get.snackbar(
          'Error',
          failure.message,
          snackPosition: SnackPosition.TOP,
          backgroundColor: Colors.red,
          colorText: Colors.white,
        );
      },
      (paginatedResult) {
        if (_currentPage.value == 1) {
          _creditNotes.value = paginatedResult.data;
          _removedSincePageOne = 0;
          if (!_hasActiveFilters()) {
            updateCache(paginatedResult.data);
          }
        } else {
          // Sin repetir lo que ya se ve (tras crear, todo corre una posición).
          _creditNotes.assignAll(appendPageUnique<CreditNote>(
              _creditNotes, paginatedResult.data, (cn) => cn.id));
        }
        _paginationMeta.value = paginatedResult.meta;
      },
    );
  }

  bool _hasActiveFilters() {
    return _selectedStatus.value != null ||
        _selectedType.value != null ||
        _selectedReason.value != null ||
        _invoiceId.value != null ||
        _customerId.value != null ||
        _startDate.value != null ||
        _endDate.value != null;
  }

  Future<void> loadMoreCreditNotes() async {
    if (!hasNextPage || isLoadingMore) return;

    _isLoadingMore.value = true;
    final next = _currentPage.value + 1;

    try {
      // Tras eliminar, el servidor corrió todo hacia atrás: se vuelve a
      // pedir lo necesario para no saltarse ninguna nota.
      final first = firstPageToFetch(
          nextPage: next,
          removed: _removedSincePageOne,
          limit: _paginationMeta.value?.limit ?? _itemsPerPage.value);
      for (var p = first; p < next; p++) {
        final r = await _getCreditNotesUseCase(_queryParams(p));
        r.fold((_) {}, (page) {
          _creditNotes.assignAll(appendPageUnique<CreditNote>(
              _creditNotes, page.data, (cn) => cn.id));
        });
      }
      _removedSincePageOne = 0;
      _currentPage.value = next;
      await loadCreditNotes(showLoading: false);
    } finally {
      _isLoadingMore.value = false;
    }
  }

  Future<void> refreshCreditNotes() async {
    _isRefreshing.value = true;
    _currentPage.value = 1;
    invalidateCache();
    await loadCreditNotes(showLoading: false, forceRefresh: true);
    _isRefreshing.value = false;
  }

  // ==================== FILTERS ====================

  void setStatusFilter(CreditNoteStatus? status) {
    _selectedStatus.value = status;
    _currentPage.value = 1;
    loadCreditNotes();
  }

  void setTypeFilter(CreditNoteType? type) {
    _selectedType.value = type;
    _currentPage.value = 1;
    loadCreditNotes();
  }

  void setReasonFilter(CreditNoteReason? reason) {
    _selectedReason.value = reason;
    _currentPage.value = 1;
    loadCreditNotes();
  }

  void setInvoiceFilter(String? id) {
    _invoiceId.value = id;
    _currentPage.value = 1;
    loadCreditNotes();
  }

  void setCustomerFilter(String? id) {
    _customerId.value = id;
    _currentPage.value = 1;
    loadCreditNotes();
  }

  void setDateRange(DateTime? start, DateTime? end) {
    _startDate.value = start;
    _endDate.value = end;
    _currentPage.value = 1;
    loadCreditNotes();
  }

  void clearFilters() {
    searchController.clear();
    _searchQuery.value = '';
    _selectedStatus.value = null;
    _selectedType.value = null;
    _selectedReason.value = null;
    _invoiceId.value = null;
    _customerId.value = null;
    _startDate.value = null;
    _endDate.value = null;
    _currentPage.value = 1;
    loadCreditNotes();
  }

  void setSorting(String sortBy, String sortOrder) {
    _sortBy.value = sortBy;
    _sortOrder.value = sortOrder;
    _currentPage.value = 1;
    loadCreditNotes();
  }

  // ==================== ACTIONS ====================

  /// Notas con una acción en curso (confirmar o anular). El botón se
  /// deshabilita y muestra que está trabajando: antes no había ninguna señal
  /// y el cajero volvía a tocar "Confirmar" mientras el servidor terminaba.
  final _busyIds = <String>{}.obs;
  bool isBusy(String id) => _busyIds.contains(id);

  Future<void> confirmCreditNote(String id) => _runStatusChange(
        id,
        action: () => _confirmCreditNoteUseCase(id),
        doneTitle: 'Confirmada',
        doneMessage: 'Nota de crédito confirmada',
        errorTitle: 'No se pudo confirmar',
      );

  Future<void> cancelCreditNote(String id) => _runStatusChange(
        id,
        action: () => _cancelCreditNoteUseCase(id),
        doneTitle: 'Cancelada',
        doneMessage: 'Nota de crédito cancelada',
        errorTitle: 'No se pudo cancelar',
      );

  /// Un solo camino para confirmar/anular: una vez por nota, con estado de
  /// carga, y al terminar (bien o mal) se vuelve a leer la lista para mostrar
  /// el estado real (el servidor pudo terminarla aunque la respuesta fallara).
  Future<void> _runStatusChange(
    String id, {
    required Future<Either<Failure, CreditNote>> Function() action,
    required String doneTitle,
    required String doneMessage,
    required String errorTitle,
  }) async {
    if (_busyIds.contains(id)) return;
    _busyIds.add(id);
    try {
      final result = await action();
      result.fold(
        (failure) => FuturisticNotifications.showError(
          errorTitle,
          reasonForUser(failure.message),
        ),
        (creditNote) {
          final index = _creditNotes.indexWhere((cn) => cn.id == id);
          if (index != -1) _creditNotes[index] = creditNote;
          FuturisticNotifications.showSuccess(
            doneTitle,
            '$doneMessage${creditNote.number.isNotEmpty ? ' (${creditNote.number})' : ''}',
          );
        },
      );
    } catch (e) {
      FuturisticNotifications.showError(
        errorTitle,
        reasonForUser('$e'.replaceFirst(RegExp(r'^Exception: '), '')),
      );
    } finally {
      _busyIds.remove(id);
      invalidateCache();
      if (!isClosed) await loadCreditNotes(showLoading: false, forceRefresh: true);
    }
  }

  Future<void> deleteCreditNote(String id) async {
    final confirmed = await Get.dialog<bool>(
      AlertDialog(
        title: const Text('Confirmar eliminación'),
        content: const Text('¿Está seguro de eliminar esta nota de crédito?'),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Get.back(result: true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    try {
      final result = await _deleteCreditNoteUseCase(id);

      result.fold(
        (failure) {
          replacePreviousSnackbar();
          if (!AutomaticWork.swallow('Error', failure.message)) Get.snackbar(
            'Error',
            failure.message,
            snackPosition: SnackPosition.TOP,
            backgroundColor: Colors.red,
            colorText: Colors.white,
          );
        },
        (_) {
          // Remover de la lista
          _creditNotes.removeWhere((cn) => cn.id == id);
          _removedSincePageOne++;
          invalidateCache();

          replacePreviousSnackbar();
          Get.snackbar(
            'Eliminada',
            'Nota de crédito eliminada exitosamente',
            snackPosition: SnackPosition.TOP,
            backgroundColor: Colors.green,
            colorText: Colors.white,
          );
        },
      );
    } catch (e) {
      replacePreviousSnackbar();
      if (!AutomaticWork.swallow('Error', 'Error al eliminar: $e')) Get.snackbar(
        'Error',
        'Error al eliminar: $e',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    }
  }

  // ==================== PDF DOWNLOAD ====================

  Future<void> downloadPdf(String id) async {
    try {
      replacePreviousSnackbar();
      Get.snackbar(
        'Descargando',
        'Generando PDF...',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.blue,
        colorText: Colors.white,
        duration: const Duration(seconds: 2),
      );

      final result = await _downloadCreditNotePdfUseCase(id);

      result.fold(
        (failure) {
          replacePreviousSnackbar();
          if (!AutomaticWork.swallow('Error', failure.message)) Get.snackbar(
            'Error',
            failure.message,
            snackPosition: SnackPosition.TOP,
            backgroundColor: Colors.red,
            colorText: Colors.white,
          );
        },
        (pdfBytes) async {
          // Encontrar la nota de crédito para obtener el número
          final creditNote = _creditNotes.firstWhereOrNull((cn) => cn.id == id);
          final fileName = creditNote != null
              ? 'nota-credito-${creditNote.number}.pdf'
              : 'nota-credito-$id.pdf';

          // Guardar el PDF
          final directory = await getApplicationDocumentsDirectory();
          final filePath = '${directory.path}/$fileName';
          final file = File(filePath);
          await file.writeAsBytes(pdfBytes);

          replacePreviousSnackbar();
          Get.snackbar(
            'Descarga Completa',
            'PDF guardado en: $filePath',
            snackPosition: SnackPosition.TOP,
            backgroundColor: Colors.green,
            colorText: Colors.white,
            duration: const Duration(seconds: 5),
          );
        },
      );
    } catch (e) {
      replacePreviousSnackbar();
      if (!AutomaticWork.swallow('Error', 'Error al descargar PDF: $e')) Get.snackbar(
        'Error',
        'Error al descargar PDF: $e',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    }
  }

  // ==================== NAVIGATION ====================

  void goToDetail(String id) {
    Get.toNamed('/credit-notes/detail/$id');
  }

  void goToCreate({String? invoiceId}) {
    // Al volver, la nota creada se ve de primera sin refrescar a mano
    // (antes la lista no se enteraba del resultado del formulario).
    final nav = invoiceId != null
        ? Get.toNamed('/credit-notes/create', arguments: {'invoiceId': invoiceId})
        : Get.toNamed('/credit-notes/create');
    nav?.then(_applyFormResult);
  }

  void goToEdit(String id) {
    Get.toNamed('/credit-notes/edit/$id')?.then(_applyFormResult);
  }

  void _applyFormResult(dynamic result) {
    if (result is CreditNote && !isClosed) applyCreditNoteChange(result);
  }

  /// Nota creada o con estado nuevo: nueva arriba, las demás en su lugar.
  void applyCreditNoteChange(CreditNote note) {
    final wasShown = _creditNotes.any((cn) => cn.id == note.id);
    _creditNotes.assignAll(upsertFirst<CreditNote>(
        _creditNotes, note, (cn) => cn.id, keep: matchesActiveFilters));
    if (wasShown && !_creditNotes.any((cn) => cn.id == note.id)) {
      _removedSincePageOne++;
    }
    _keepCacheInStep();
  }

  /// Nota eliminada (p. ej. desde su detalle): sale de la lista al instante.
  void removeCreditNoteFromList(String id) {
    if (_creditNotes.any((cn) => cn.id == id)) _removedSincePageOne++;
    _creditNotes.assignAll(
        removeById<CreditNote>(_creditNotes, id, (cn) => cn.id));
    _keepCacheInStep();
  }

  void _keepCacheInStep() {
    if (_currentPage.value == 1 &&
        _searchQuery.value.isEmpty &&
        !_hasActiveFilters()) {
      updateCache(_creditNotes.toList());
    }
  }
}
