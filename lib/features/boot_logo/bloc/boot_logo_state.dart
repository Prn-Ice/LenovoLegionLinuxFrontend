import 'package:equatable/equatable.dart';

import '../../../core/models/app_failure.dart';
import '../models/boot_logo_image.dart';
import '../models/boot_logo_status.dart';

class BootLogoState extends Equatable {
  const BootLogoState({
    required this.status,
    required this.selectedImagePath,
    required String? validationError,
    this.image,
    required this.isLoading,
    required this.isApplying,
    required this.errorMessage,
    required this.noticeMessage,
  }) : _fileError = validationError;

  factory BootLogoState.initial() => const BootLogoState(
    status: null,
    selectedImagePath: null,
    validationError: null,
    isLoading: false,
    isApplying: false,
    errorMessage: null,
    noticeMessage: null,
  );

  static const _unset = Object();

  final BootLogoStatus? status;
  final String? selectedImagePath;
  final BootLogoImage? image;
  final String? _fileError;
  String? get validationError => _fileError ?? image?.dimensionError(status);
  final bool isLoading;
  final bool isApplying;
  final AppFailure? errorMessage;
  final String? noticeMessage;

  bool get canApply =>
      status != null &&
      image != null &&
      selectedImagePath != null &&
      validationError == null &&
      !isApplying;

  BootLogoState copyWith({
    Object? status = _unset,
    Object? selectedImagePath = _unset,
    Object? validationError = _unset,
    Object? image = _unset,
    bool? isLoading,
    bool? isApplying,
    Object? errorMessage = _unset,
    Object? noticeMessage = _unset,
  }) {
    return BootLogoState(
      status: status == _unset ? this.status : status as BootLogoStatus?,
      selectedImagePath: selectedImagePath == _unset
          ? this.selectedImagePath
          : selectedImagePath as String?,
      image: image == _unset ? this.image : image as BootLogoImage?,
      validationError: validationError == _unset
          ? _fileError
          : validationError as String?,
      isLoading: isLoading ?? this.isLoading,
      isApplying: isApplying ?? this.isApplying,
      errorMessage: errorMessage == _unset
          ? this.errorMessage
          : AppFailure.optional(errorMessage),
      noticeMessage: noticeMessage == _unset
          ? this.noticeMessage
          : noticeMessage as String?,
    );
  }

  @override
  List<Object?> get props => [
    status,
    selectedImagePath,
    _fileError,
    image,
    isLoading,
    isApplying,
    errorMessage,
    noticeMessage,
  ];
}
