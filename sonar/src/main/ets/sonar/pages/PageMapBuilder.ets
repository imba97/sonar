import { LoginPage } from './LoginPage';
import { AlbumDetailPage } from './AlbumDetailPage';
import { CacheSettingsPage } from './CacheSettingsPage';
import { ExportConfigPage } from './ExportConfigPage';
import { OfflineSongsPage } from './OfflineSongsPage';
import { SearchPage } from './SearchPage';
import { SongDetailPage } from './SongDetailPage';
import { ServerSettingsContent } from '../components/settings/ServerSettingsContent';
import { SecondaryHdsDestination } from '../components/navigation/SecondaryHdsDestination';

@Builder
function buildServerSettingsContent() {
  ServerSettingsContent()
}

@Component
struct ServerNavPage {
  build() {
    SecondaryHdsDestination({
      title: '服务器',
      content: buildServerSettingsContent
    })
  }
}

@Builder
function buildCacheSettingsContent() {
  CacheSettingsPage()
}

@Builder
function buildExportConfigContent() {
  ExportConfigPage()
}

@Component
struct CacheSettingsNavPage {
  build() {
    SecondaryHdsDestination({
      title: '缓存设置',
      content: buildCacheSettingsContent
    })
  }
}

@Component
struct ExportConfigNavPage {
  build() {
    SecondaryHdsDestination({
      title: '导出配置',
      content: buildExportConfigContent
    })
  }
}

@Builder
function buildUnknownPage(name: string) {
  Column() {
    Text(`未找到页面: ${name}`)
      .fontSize(16)
      .fontColor('#1C1C1E')
  }
  .width('100%')
  .height('100%')
  .justifyContent(FlexAlign.Center)
  .alignItems(HorizontalAlign.Center)
}

@Builder
export function PageMap(name: string) {
  if (name === 'LoginPage') {
    LoginPage()
  } else if (name === 'AlbumDetailPage') {
    AlbumDetailPage()
  } else if (name === 'SongDetailPage') {
    SongDetailPage()
  } else if (name === 'OfflineSongsPage') {
    OfflineSongsPage()
  } else if (name === 'SearchPage') {
    SearchPage()
  } else if (name === 'CacheSettingsPage') {
    CacheSettingsNavPage()
  } else if (name === 'ExportConfigPage') {
    ExportConfigNavPage()
  } else if (name === 'ServerPage') {
    ServerNavPage()
  } else {
    NavDestination() {
      buildUnknownPage(name)
    }
    .hideTitleBar(true)
  }
}
