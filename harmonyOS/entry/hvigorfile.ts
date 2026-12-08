import { hapTasks, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';
import { hvigor, HvigorNode, HvigorPlugin } from '@ohos/hvigor';

/**
 * The AppGallery edition (release builds) does not request FILE_ACCESS_PERSIST: on phones it is a restricted
 * permission that the release profile does not grant. Without it the app saves into its Downloads folder (and
 * folders inside it) instead of any folder chosen with the system picker. Debug builds keep the permission.
 */
function storeEdition(): HvigorPlugin {
  return {
    pluginId: 'arcusStoreEdition',
    apply(node: HvigorNode): void {
      hvigor.nodesEvaluated(() => {
        const context = node.getContext(OhosPluginId.OHOS_HAP_PLUGIN) as OhosHapContext;
        if (context.getBuildMode() !== 'release') { return; }
        const moduleJson = context.getModuleJsonOpt();
        moduleJson.module.requestPermissions = (moduleJson.module.requestPermissions ?? [])
          .filter((permission) => permission.name !== 'ohos.permission.FILE_ACCESS_PERSIST');
        context.setModuleJsonOpt(moduleJson);
      });
    }
  };
}

export default { system: hapTasks, plugins: [storeEdition()] };
