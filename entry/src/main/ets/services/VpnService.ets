import { bundleManager, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { vpnExtension } from '@kit.NetworkKit';
import nativeCore from 'libentry.so';

const VPN_ABILITY_NAME: string = 'ClashVpnExtensionAbility';

export interface VpnStartResult {
  ok: boolean;
  message: string;
}

function createVpnWant(): Want {
  return {
    bundleName: bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).name,
    abilityName: VPN_ABILITY_NAME
  };
}

export class VpnService {
  static async start(): Promise<VpnStartResult> {
    try {
      const result = await Promise.race([
        vpnExtension.startVpnExtensionAbility(createVpnWant()),
        VpnService.timeout(5000)
      ]);
      if (result === 'timeout') {
        return { ok: false, message: 'VPN 启动超时，请检查系统 VPN 授权状态' };
      }
      return { ok: true, message: 'VPN 已启动，等待核心...' };
    } catch (err) {
      const code: number = (err as BusinessError).code;
      const reason: string = code === 16000001 ? '未找到 VPN 扩展' : 'VPN 启动失败';
      const detail: string = typeof code === 'number' ? `（错误码 ${code}）` : '';
      return { ok: false, message: reason + detail };
    }
  }

  static async stop(): Promise<boolean> {
    try {
      const result = await Promise.race([
        vpnExtension.stopVpnExtensionAbility(createVpnWant()),
        VpnService.timeout(3000)
      ]);
      if (result === 'timeout') {
        return false;
      }
      return true;
    } catch (err) {
      return false;
    }
  }

  private static timeout(ms: number): Promise<string> {
    return new Promise<string>((resolve: (value: string) => void) => {
      setTimeout(() => { resolve('timeout') }, ms);
    });
  }

  static async protectSocket(fd: number): Promise<boolean> {
    try {
      nativeCore.protectSocket(fd);
      return true;
    } catch (err) {
      return false;
    }
  }
}
