import '../../domain/entities/branch_setting.dart';
import 'store_branch_identity_registry.dart';

/// Prefer the freshly loaded row when a company's saved group has changed.
String branchSettingDisplayName(
  BranchSetting branch,
) => StoreBranchIdentityRegistry.displayName(
  branch.branchName,
  branch.branchGroup == null
      ? null
      : {branch.branchName.trim().toUpperCase(): branch.branchGroup!.trim()},
);
