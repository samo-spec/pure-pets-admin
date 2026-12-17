from pathlib import Path

root = Path("/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects")
admin = root / "Pure Pets Admin"
users = root / "Pure Pets Users IOS"
infra = root / "Pure Pets Infra"

editor = (admin / "PurePetsAdmin/AccessorySection/PPAccessoryEditorView.swift").read_text()
command = (admin / "PurePetsAdmin/AccessorySection/PPInventoryCommandService.swift").read_text()
user_model = (users / "Pure Pets/MainApp/PetsAdsFiles/PetImageItem.m").read_text()
viewer_model = (users / "Pure Pets/MainApp/Accessories/AccessFiles/PPAccessoryViewerModels.swift").read_text()
viewer_components = (users / "Pure Pets/MainApp/Accessories/AccessFiles/PPAccessoryViewerComponents.swift").read_text()
shared_viewer = (users / "Pure Pets/Shared/Components/PPMediaViewer.swift").read_text()
universal = (users / "Pure Pets/MainApp/PetsAdsFiles/PetsAdvertiseImagesAndCells/PPUniversalCellViewModel.m").read_text()
feature = (users / "Pure Pets/EnumValues.h").read_text()
backend = (infra / "functions/validateInventoryChange.js").read_text()

checks = {
    "admin_upload_writes_mp4_and_poster": (
        'videoRef.putFile(from: payload.fileURL' in editor
        and 'posterRef.putData(payload.thumbnailData' in editor
    ),
    "admin_save_sends_canonical_image_meta": 'payload["imageMeta"] = accessory.imageMeta ?? []' in command,
    "admin_readback_checks_video_before_commit": (
        'catalogVideoMetadataIsConfirmed(' in editor
        and editor.index('catalogVideoMetadataIsConfirmed(') < editor.index('self.commitSavedAccessory(confirmed)')
        and editor.index('catalogVideoMetadataIsConfirmed(') < editor.index('self.clearStandardInventoryRecovery()')
    ),
    "admin_mismatch_keeps_retryable_update": (
        'preserveVideoPersistenceRecovery(' in editor
        and 'action: "update"' in editor
        and 'expectedRevision: confirmedRevision > 0 ? confirmedRevision : nil' in editor
        and 'pendingStandardRequest = retryRequest' in editor
    ),
    "admin_reopen_restores_pending_video_tile": (
        'restoreMediaDraft(from: draft)' in editor
        and 'pendingStandardCommerce = payload["commerce"] as? [String: Any]' in editor
    ),
    "admin_recovery_is_not_cleared_on_media_mismatch": (
        'errorMessage = message' in editor
        and 'completeSuccessfulSave(message:' not in editor[editor.index('private func preserveVideoPersistenceRecovery'):editor.index('private func alignedImageMetadata')]
    ),
    "users_model_maps_video_url_and_poster": (
        'videoURL' in user_model
        and 'thumbnail_url' in user_model
        and 'media_type' in user_model
    ),
    "users_detail_viewer_maps_video": (
        'videoURL' in viewer_model
        and 'isVideo' in viewer_model
    ),
    "users_detail_tap_opens_video_viewer": (
        'if item.isVideo' in viewer_components
        and 'PPMediaViewer(' in viewer_components
        and 'if item.isVideo' in shared_viewer
        and 'PPMediaViewerVideo(' in shared_viewer
    ),
    "users_universal_cell_supports_video": (
        'PPUniversalFirstMediaMetadata' in universal
        and 'video_url' in universal
        and 'firstIsVideo' in universal
    ),
    "video_feature_flag_defaults_on": 'return YES;' in feature[feature.index('static inline BOOL PPReusableVideoMediaDefaultEnabled'):feature.index('static inline BOOL PPReusableVideoMediaEnabled')],
    "infra_contract_accepts_mixed_media": (
        'imageMeta' in backend
        and 'validateCatalogMediaMetadata' in backend
        and 'projectCatalogImageURLs' in backend
    ),
}

failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(f'{"PASS" if passed else "FAIL"}  {name}')
if failed:
    raise SystemExit(f'{len(failed)} contract check(s) failed: {failed}')
print(f'PASS  {len(checks)} focused source-contract checks')
