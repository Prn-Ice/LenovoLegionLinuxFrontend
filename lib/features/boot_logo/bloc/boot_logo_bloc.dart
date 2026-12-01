import 'dart:io';

import 'package:riverbloc/riverbloc.dart';

import '../../../core/models/app_failure.dart';
import '../repository/boot_logo_repository.dart';
import 'boot_logo_event.dart';
import 'boot_logo_state.dart';

class BootLogoBloc extends Bloc<BootLogoEvent, BootLogoState> {
  BootLogoBloc({required this._repository}) : super(BootLogoState.initial()) {
    on<BootLogoStarted>(_onStarted);
    on<BootLogoFileSelected>(_onFileSelected);
    on<BootLogoApplyRequested>(_onApplyRequested);
    on<BootLogoRestoreRequested>(_onRestoreRequested);
    on<BootLogoRefreshRequested>(_onRefreshRequested);
  }

  final BootLogoRepository _repository;

  Future<void> _onStarted(
    BootLogoStarted event,
    Emitter<BootLogoState> emit,
  ) async {
    emit(state.copyWith(isLoading: true, errorMessage: null));
    await _reloadState(emit);
  }

  Future<void> _onRefreshRequested(
    BootLogoRefreshRequested event,
    Emitter<BootLogoState> emit,
  ) async {
    await _reloadState(emit);
  }

  int _selection = 0;

  Future<void> _onFileSelected(
    BootLogoFileSelected event,
    Emitter<BootLogoState> emit,
  ) async {
    final selection = ++_selection;
    final path = event.imagePath;
    emit(
      state.copyWith(
        selectedImagePath: path.isEmpty ? null : path,
        image: null,
        validationError: null,
        errorMessage: null,
        noticeMessage: null,
      ),
    );
    if (path.isEmpty) return;

    try {
      final image = await _repository.readImage(path);
      if (selection == _selection) emit(state.copyWith(image: image));
    } on FormatException catch (error) {
      if (selection == _selection) {
        emit(state.copyWith(validationError: error.message));
      }
    } on FileSystemException {
      if (selection == _selection) {
        emit(
          state.copyWith(
            validationError:
                'Could not read the image. Choose a readable file.',
          ),
        );
      }
    }
  }

  Future<void> _onApplyRequested(
    BootLogoApplyRequested event,
    Emitter<BootLogoState> emit,
  ) async {
    final imagePath = state.selectedImagePath;
    if (imagePath == null || !state.canApply) {
      return;
    }

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );

    try {
      await _repository.enableBootLogo(imagePath, state.image!);
      await _reloadState(
        emit,
        noticeMessage: 'Boot logo applied successfully.',
      );
    } on BootLogoRepositoryException catch (error) {
      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  Future<void> _onRestoreRequested(
    BootLogoRestoreRequested event,
    Emitter<BootLogoState> emit,
  ) async {
    if (state.isApplying) {
      return;
    }

    emit(
      state.copyWith(isApplying: true, errorMessage: null, noticeMessage: null),
    );

    try {
      await _repository.restoreBootLogo();
      await _reloadState(emit, noticeMessage: 'Boot logo restored to default.');
    } on BootLogoRepositoryException catch (error) {
      emit(state.copyWith(isApplying: false, errorMessage: error));
    }
  }

  Future<void> _reloadState(
    Emitter<BootLogoState> emit, {
    String? noticeMessage,
  }) async {
    try {
      final snapshot = await _repository.loadSnapshot();
      emit(
        state.copyWith(
          status: snapshot.status,
          isLoading: false,
          isApplying: false,
          noticeMessage: noticeMessage,
        ),
      );
    } catch (error) {
      emit(
        state.copyWith(
          isLoading: false,
          isApplying: false,
          errorMessage: AppFailure.from(
            error,
            message: 'Failed to load boot logo status: $error',
          ),
        ),
      );
    }
  }
}
