import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { ClashProfile, createLocalProfile, ProfileState } from '../models/Profile';
import { ClashConfigParserService, ParsedProxyNode } from './ClashConfigParserService';
import { GenericSubscriptionConverterService, ConvertedSubscription } from './GenericSubscriptionConverterService';
import { ProfileStore } from './ProfileStore';

export interface FileImportResult {
  ok: boolean;
  message: string;
  state: ProfileState;
}

export class LocalFileImportService {
  static async pickAndImport(context: common.Context): Promise<FileImportResult> {
    const state: ProfileState = await ProfileStore.load(context);
    let action: string = '选择文件';
    try {
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const uris: string[] = await documentPicker.select({
        maxSelectNumber: 1,
        fileSuffixFilters: ['YAML|.yaml,.yml', 'Text|.txt,.conf', 'All|.*']
      });
      if (uris.length === 0) {
        return LocalFileImportService.failure('未选择文件', state);
      }

      const uri: string = uris[0];
      action = '读取文件';
      const content: string = await LocalFileImportService.readPickedFile(uri);
      action = '导入配置';
      return await LocalFileImportService.importFromContent(context, content, uri);
    } catch (err) {
      const code: number = (err as BusinessError).code;
      const detail: string = typeof code === 'number' ? `（错误码 ${code}）` : '';
      return LocalFileImportService.failure(`${action}失败${detail}`, state);
    }
  }

  private static async readPickedFile(uri: string): Promise<string> {
    // readText 只接受沙箱路径，选择器返回的 URI 需通过 open 读取。
    const file: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const buffer: ArrayBuffer = new ArrayBuffer(64 * 1024);
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      const parts: string[] = [];
      let count: number = await fileIo.read(file.fd, buffer);
      while (count > 0) {
        parts.push(decoder.decodeToString(new Uint8Array(buffer, 0, count), { stream: true }));
        count = await fileIo.read(file.fd, buffer);
      }
      parts.push(decoder.decodeToString(new Uint8Array(0)));
      return parts.join('');
    } finally {
      await fileIo.close(file);
    }
  }

  static async importFromContent(context: common.Context, content: string, fileName: string): Promise<FileImportResult> {
    const state: ProfileState = await ProfileStore.load(context);
    if (content.trim().length === 0) {
      return LocalFileImportService.failure('文件内容为空', state);
    }

    const converted: ConvertedSubscription = GenericSubscriptionConverterService.normalizeToClashYaml(content);
    if (!converted.ok) {
      return LocalFileImportService.failure(converted.message, state);
    }

    const uid: string = `file_${Date.now()}`;
    const dir: string = `${context.filesDir}/profiles`;
    await LocalFileImportService.ensureDir(dir);
    const path: string = `${dir}/${uid}.yaml`;
    const bytesWritten: number = await LocalFileImportService.writeText(path, converted.text);

    const nodes: ParsedProxyNode[] = ClashConfigParserService.parseProxyNodes(converted.text);
    const profileName: string = LocalFileImportService.cleanFileName(fileName);
    const profile: ClashProfile = createLocalProfile(
      profileName,
      path,
      nodes.length,
      LocalFileImportService.formatBytes(bytesWritten)
    );
    const nextState: ProfileState = await ProfileStore.replace(context, profile);

    const message: string = converted.converted ?
      `已将文件转换为 Clash YAML，解析 ${nodes.length} 个节点` :
      `已导入文件，解析 ${nodes.length} 个节点`;

    return {
      ok: true,
      message: message,
      state: nextState
    };
  }

  static async importYamlText(context: common.Context, yaml: string, profileName: string): Promise<FileImportResult> {
    const state: ProfileState = await ProfileStore.load(context);
    if (yaml.trim().length === 0) {
      return LocalFileImportService.failure('YAML 内容为空', state);
    }

    const isClashFormat: boolean = yaml.indexOf('proxies:') >= 0 ||
      yaml.indexOf('proxy-providers:') >= 0 ||
      yaml.indexOf('proxy-groups:') >= 0 ||
      yaml.indexOf('rules:') >= 0;

    if (!isClashFormat) {
      return LocalFileImportService.failure('文件内容不是 Clash/Mihomo YAML 格式', state);
    }

    const uid: string = `file_${Date.now()}`;
    const dir: string = `${context.filesDir}/profiles`;
    await LocalFileImportService.ensureDir(dir);
    const path: string = `${dir}/${uid}.yaml`;
    const bytesWritten: number = await LocalFileImportService.writeText(path, yaml);

    const nodes: ParsedProxyNode[] = ClashConfigParserService.parseProxyNodes(yaml);
    const name: string = profileName.length > 0 ? profileName : '本地文件';
    const profile: ClashProfile = createLocalProfile(
      name,
      path,
      nodes.length,
      LocalFileImportService.formatBytes(bytesWritten)
    );
    const nextState: ProfileState = await ProfileStore.replace(context, profile);

    return {
      ok: true,
      message: `已导入本地配置，解析 ${nodes.length} 个节点`,
      state: nextState
    };
  }

  private static cleanFileName(fileName: string): string {
    if (fileName.length === 0) {
      return '本地文件';
    }

    let name: string = fileName;

    const lastSlash: number = Math.max(name.lastIndexOf('/'), name.lastIndexOf('\\'));
    if (lastSlash >= 0) {
      name = name.substring(lastSlash + 1);
    }

    const lastDot: number = name.lastIndexOf('.');
    if (lastDot > 0) {
      name = name.substring(0, lastDot);
    }

    return name.length > 0 ? name : '本地文件';
  }

  private static async ensureDir(path: string): Promise<void> {
    try {
      await fileIo.mkdir(path, true);
    } catch (err) {
    }
  }

  private static async writeText(path: string, text: string): Promise<number> {
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      return await fileIo.write(file.fd, text);
    } finally {
      if (file) {
        try {
          fileIo.closeSync(file);
        } catch (err) {
        }
      }
    }
  }

  private static formatBytes(length: number): string {
    if (length < 1024) {
      return `${length} B`;
    }
    if (length < 1024 * 1024) {
      return `${Math.round(length / 1024)} KB`;
    }
    return `${Math.round(length / 1024 / 1024)} MB`;
  }

  private static failure(message: string, state: ProfileState): FileImportResult {
    return {
      ok: false,
      message: message,
      state: state
    };
  }
}
