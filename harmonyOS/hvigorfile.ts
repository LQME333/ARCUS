import { appTasks, OhosAppContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';
import { hvigor, HvigorNode, HvigorPlugin } from '@ohos/hvigor';
import * as fs from 'fs';
import * as path from 'path';

/**
 * Release builds (the AppGallery edition) are signed with the "release" signing configuration when this machine
 * has one in .sign/sign-config.json5 (created in DevEco Studio, never committed). Debug builds keep "default".
 */
function storeSigning(): HvigorPlugin {
  return {
    pluginId: 'arcusStoreSigning',
    apply(node: HvigorNode): void {
      hvigor.nodesEvaluated(() => {
        const context = node.getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext;
        // ARCUS_DEBUG_SIGNING=1 keeps the debug signature, to install the store edition on a test phone for screenshots.
        if (context.getBuildMode() !== 'release' || process.env.ARCUS_DEBUG_SIGNING === '1') { return; }
        const configs = path.join(__dirname, '.sign', 'sign-config.json5');
        if (!fs.existsSync(configs) || !/"name"\s*:\s*"release"/.test(fs.readFileSync(configs, 'utf8'))) { return; }
        const profile = context.getBuildProfileOpt();
        for (const product of profile.app.products ?? []) { product.signingConfig = 'release'; }
        context.setBuildProfileOpt(profile);
      });
    }
  };
}

export default { system: appTasks, plugins: [storeSigning()] };
