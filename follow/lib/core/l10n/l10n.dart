import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:follow/core/theme/theme_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'l10n.g.dart';

/// Supported locales and full bilingual UI strings (`zh` + `en`).
class AppLocalizations {
  static const List<Locale> supportedLocales = [
    Locale('zh', 'CN'),
    Locale('en', 'US'),
  ];

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations) ??
        AppLocalizations(const Locale('zh', 'CN'));
  }

  final Locale locale;
  AppLocalizations(this.locale);

  @visibleForTesting
  static Map<String, Map<String, String>> get localizedValues =>
      _localizedValues;

  static final Map<String, Map<String, String>> _localizedValues = {
    'en': {
      // Navigation & Core
      'home': 'Home',
      'library': 'Library',
      'search': 'Search',
      'downloads': 'Downloads',
      'settings': 'Settings',
      'recentlyPlayed': 'Recently Played',
      'favorites': 'Favorites',
      'tracks': 'Tracks',
      'artists': 'Artists',
      'albums': 'Albums',
      'playlists': 'Playlists',
      'nowPlaying': 'Now Playing',
      'lyrics': 'Lyrics',
      'noLyrics': 'No lyrics available',
      'instrumentalTrack': 'Instrumental',
      'audioQuality': 'Audio quality',
      'streamAudioQuality': 'Streaming quality',
      'downloadAudioQuality': 'Download quality',
      'originalAudio': 'Original',
      'offlineAudio': 'Offline audio',
      'downloading': 'Downloading',
      'downloaded': 'Downloaded',
      'download': 'Download',
      'delete': 'Delete',
      'appearance': 'Appearance',
      'theme': 'Theme',
      'light': 'Light',
      'dark': 'Dark',
      'system': 'System',
      'language': 'Language',
      'account': 'Account',
      'logout': 'Logout',
      'storage': 'Storage',
      'clearCache': 'Clear Cache',
      'login': 'Login',
      'register': 'Register',
      'email': 'Email',
      'password': 'Password',
      'username': 'Username',
      'loginIdentifier': 'Username or email',
      'cancel': 'Cancel',
      'confirm': 'Confirm',
      'save': 'Save',
      'close': 'Close',
      'error': 'Error',
      'loading': 'Loading...',
      'loadingShort': 'Loading',
      'noData': 'No data',
      'retry': 'Retry',
      'rememberIdentifier': 'Remember account',
      'unknownArtist': 'Unknown Artist',
      'unknownSong': 'Unknown Song',
      'operationFailed': 'Operation failed. Please try again.',
      'loadFailed': 'Failed to load',

      // Auth
      'welcomeBack': 'Welcome back',
      'createAccount': 'Create an account',
      'usernameLengthError': 'Username must be 3–32 characters',
      'identifierRequiredError': 'Please enter your username or email',
      'invalidEmailError': 'Please enter a valid email address',
      'passwordMinError': 'Password must be at least 6 characters',
      'passwordLengthError': 'Password must be 6–128 characters',
      'passwordWhitespaceError': 'Password cannot contain whitespace',
      'noAccountRegister': "Don't have an account? Register",
      'hasAccountLogin': 'Already have an account? Login',
      'invalidCredentialsError': 'Invalid username/email or password',
      'emailAlreadyRegisteredError': 'Email is already registered',
      'tooManyRequestsError': 'Too many requests. Please try again later.',
      'networkErrorRetry': 'Network error. Please try again later.',

      // Home & Playlists
      'welcome': 'Welcome',
      'helloUser': 'Hello, {name}',
      'homeSubtitle': 'Start enjoying your music',
      'playlistsLoadFailedRetry': 'Failed to load playlists, tap to retry',
      'createPlaylist': 'New Playlist',
      'managePlaylist': 'Manage playlist',
      'editPlaylist': 'Edit playlist',
      'playlistDescription': 'Description',
      'playlistShared': 'Share with family members',
      'reorderPlaylist': 'Reorder tracks',
      'deletePlaylist': 'Delete playlist',
      'deletePlaylistConfirm':
          'Delete “{name}”? This removes the playlist and its track list.',
      'noFavorites': 'No Favorites Yet',
      'noFavoritesDesc': 'Browse your library and add songs you love',
      'removeFromFavorites': 'Remove from Favorites',
      'removedFromFavorites': 'Removed from favorites',
      'addedToFavorites': 'Added to favorites',
      'unfavorited': 'Removed from favorites',
      'favoritesLoadFailed': 'Failed to Load Favorites',
      'favoritesLoadFailedDesc':
          'Could not load your favorites. Please try again.',
      'noPlayHistory': 'No Listening History',
      'noPlayHistoryDesc': 'Pick a song from your library to start playing',
      'browseLibrary': 'Browse Library',
      'removeFromHistory': 'Remove from History',
      'removedFromHistory': 'Removed from recently played',
      'historyLoadFailed': 'Failed to Load History',
      'historyLoadFailedDesc':
          'Could not load recently played tracks. Please try again.',
      'emptyPlaylist': 'Empty Playlist',
      'emptyPlaylistEditableDesc': 'Add some songs to get started',
      'emptyPlaylistReadOnlyDesc': 'This public playlist is managed by {owner}',
      'otherFamilyMember': 'another family member',
      'removeFromPlaylist': 'Remove from Playlist',
      'removedFromPlaylist': 'Removed from playlist',
      'playlistLoadFailed': 'Failed to Load Playlist',
      'playlistLoadFailedDesc':
          'Could not load playlist tracks. Please try again.',

      // Library
      'noTracks': 'No Tracks',
      'noTracksDesc': 'Add some music to your library',
      'libraryLoadFailed': 'Failed to Load Library',
      'libraryLoadFailedDesc':
          'Could not load your library. Check your connection and try again.',
      'noAlbums': 'No Albums',
      'noAlbumsDesc': 'Albums will appear here once music is added.',
      'albumsLoadFailed': 'Failed to Load Albums',
      'albumsLoadFailedDesc': 'Could not load albums. Please try again.',
      'noArtists': 'No Artists',
      'noArtistsDesc': 'Artists will appear here once music is added.',
      'artistsLoadFailed': 'Failed to Load Artists',
      'artistsLoadFailedDesc': 'Could not load artists. Please try again.',
      'albumNoTracksDesc': 'This album has no playable tracks yet.',
      'albumTracksLoadFailed': 'Failed to Load Album Tracks',
      'albumTracksLoadFailedDesc': 'Could not load tracks for this album.',
      'artistNoTracksDesc': 'This artist has no playable tracks yet.',
      'artistTracksLoadFailed': 'Failed to Load Artist Tracks',
      'artistTracksLoadFailedDesc': 'Could not load tracks for this artist.',
      'searchLibraryHint': 'Search library...',
      'viewAllResults': 'View all',
      'refresh': 'Refresh',
      'noResults': 'No Results Found',
      'searchFailed': 'Search Failed',

      // Search
      'searchSongsHint': 'Search songs...',
      'searchSongs': 'Search Songs',
      'searchSongsDesc': 'Enter keywords to search tracks in your library',
      'noResultsForQuery': 'No songs found matching "{query}"',
      'clearFilter': 'Clear Filter',
      'searchFailedDesc': 'Could not complete your search. Please try again.',

      // Downloads
      'openDownloadFolder': 'Open Download Folder',
      'cannotOpenDownloadFolder': 'Unable to open download folder',
      'noDownloadTasks': 'No Active Downloads',
      'noDownloadTasksDesc': 'Select songs in your library to download',
      'downloadStatusEnqueued': 'Queued',
      'downloadStatusRunning': 'Downloading',
      'downloadStatusPaused': 'Paused',
      'downloadStatusComplete': 'Completed',
      'downloadStatusFailed': 'Failed',
      'noDownloadedMusic': 'No Downloaded Music',
      'noDownloadedMusicDesc':
          'Tap the "..." menu on any song in your library to download',
      'cannotPlayDownloadedTrack': 'Unable to play downloaded track',
      'cannotRevealInFolder': 'Unable to show track in folder',
      'downloadsLoadFailed': 'Failed to Load Downloads',
      'downloadsLoadFailedDesc':
          'Could not load downloaded music. Please try again.',
      'deleteDownload': 'Delete Download',
      'confirmDeleteDownload':
          'Are you sure you want to delete the downloaded "{title}"?',
      'deletedDownloadFile': 'Downloaded file deleted',
      'deleteDownloadFailed': 'Failed to delete downloaded file',
      'revealInFolder': 'Show in Folder',
      'savedInApp': 'Saved in app',

      // Player, Lyrics, Queue, Options, Dialogs
      'playlistNoTracks': 'This playlist has no songs',
      'playlistLoadFailedRetry': 'Failed to load playlist, please try again',
      'nothingPlaying': 'Nothing Playing',
      'nothingPlayingDesc':
          'Choose a song from your library to start listening.',
      'openLibrary': 'Open Library',
      'recordView': 'Record View',
      'lyricsView': 'Lyrics View',
      'favorite': 'Favorite',
      'unfavorite': 'Unfavorite',
      'pushUpClosePlaylists': 'Swipe up to close playlists',
      'releaseOpenPlaylists': 'Release to open playlists',
      'pullDownSwitchPlaylists': 'Pull down to switch playlists',
      'addedToDownloadQueue': 'Added to download queue',
      'copiedTrackInfo': 'Track info copied',
      'share': 'Share',
      'volume': 'Volume',
      'mute': 'Mute',
      'unmute': 'Unmute',
      'play': 'Play',
      'pause': 'Pause',
      'previousTrack': 'Previous',
      'nextTrack': 'Next',
      'cannotPlayNext': 'Unable to play next track',
      'playMode': 'Play Mode',
      'playModeSequenceTooltip': 'Play Mode: Sequential',
      'playModeShuffleTooltip': 'Play Mode: Shuffle',
      'playModeSingleTooltip': 'Play Mode: Repeat One',
      'playModeSequence': 'Sequential',
      'playModeShuffle': 'Shuffle',
      'playModeSingle': 'Repeat One',
      'selectedSuffix': '{label}, selected',
      'playQueue': 'Play Queue',
      'currentPlayQueue': 'Current Play Queue',
      'playQueueCount': 'Play Queue ({count})',
      'clearQueue': 'Clear Queue',
      'clearQueueTitle': 'Clear Play Queue',
      'clearQueueConfirm':
          'Are you sure you want to clear the current play queue?',
      'clear': 'Clear',
      'hideLyrics': 'Hide Lyrics',
      'showLyrics': 'Show Lyrics',
      'noLyricsDesc': 'No lyrics are available for this song yet.',
      'lyricsLoadFailed': 'Failed to Load Lyrics',
      'lyricsLoadFailedDesc': 'Could not load lyrics. Please try again.',
      'cannotSeekPlayback':
          'Unable to seek playback position. Please try again.',
      'seekToLyric': 'Jump to: {text}',
      'playFromHere': 'Play from here',
      'playFromHereLyric': 'Play from here: {text}',
      'playNextInQueue': 'Play Next',
      'addedToPlayNext': 'Added to play next',
      'addToQueue': 'Add to Queue',
      'addedToQueue': 'Added to play queue',
      'addToPlaylist': 'Add to Playlist',
      'downloadingEllipsis': 'Downloading...',
      'alreadyDownloadedLocally': 'This song is already downloaded',
      'alreadyDownloading': 'This song is already downloading',
      'addToPlaylistTitle': 'Add to Playlist',
      'chooseDestination': 'Choose destination',
      'addedToPlaylistName': 'Added to {name}',
      'addFailed': 'Failed to add. Please try again.',
      'playlistsLoadFailedShort': 'Failed to load playlists. Please try again.',
      'createPlaylistSubtitle':
          'Create a dedicated space for your favorite music',
      'playlistNameLabel': 'Playlist Name',
      'playlistNameHint': 'e.g., Weekend Road Trip',
      'playlistNameHelper': 'Up to 50 characters',
      'playlistNameRequired': 'Please enter a playlist name',
      'createPlaylistFailed':
          'Failed to create playlist. Check your connection and try again.',
      'creating': 'Creating...',
      'createPlaylistAction': 'Create Playlist',
      'playAll': 'Play All',
      'trackCountSongs': '{count} songs',
      'trackCountShort': '{count} tracks',
      'selectPlaylist': 'Select Playlist',
      'previousPlaylist': 'Previous Playlist',
      'nextPlaylist': 'Next Playlist',
      'noPlaylists': 'No Playlists',
      'noPlaylistsDesc':
          'Create a playlist to switch playback sources quickly here.',
      'playlistsDrawerLoadFailedDesc':
          'Could not load playlists. Please try again.',
      'playPlaylistTooltip': 'Play playlist {name}',
      'playlistSemantic': 'Playlist: {name}',
      'currentPlayingPlaylist': 'Currently playing playlist',
      'emptyQueue': 'Play Queue is Empty',
      'emptyQueueDesc': 'Upcoming songs will appear here once playback starts.',
      'foldedQueueCurrentTrack': 'Current song: {title}, tap to play',
      'foldedQueueTrack': 'Song: {title}, tap to play',

      // Settings & Sessions
      'downloadLocation': 'Download Location',
      'inAppStorage': 'In-app Storage',
      'changeLocation': 'Change Location',
      'openFolder': 'Open Folder',
      'resetToDefault': 'Reset to Default',
      'clearCacheSubtitle': 'Free cached album artwork and images',
      'cacheCleared': 'Cache cleared',
      'loginDevices': 'Signed-in Devices',
      'loginDevicesSubtitle': 'View and revoke family device sessions',
      'about': 'About',
      'version': 'Version',
      'confirmLogoutTitle': 'Confirm Logout',
      'confirmLogoutContent': 'Are you sure you want to log out?',
      'logoutAction': 'Log out',
      'logoutOrSwitchServer': 'Log out / Switch Server',
      'logoutOfflineConfirmContent':
          'Cannot reach the server right now. Signing out locally clears this device session so you can switch servers or sign in again.',
      'retryConnection': 'Retry Connection',
      'changePassword': 'Change password',
      'changePasswordHint': 'Other devices will be signed out.',
      'currentPassword': 'Current password',
      'newPassword': 'New password',
      'passwordChanged': 'Password changed',
      'deleteAccount': 'Delete account',
      'deleteAccountSubtitle': 'Permanently delete your account and local data',
      'accountDeleted': 'Account deleted',
      'joinWithInvitation': 'Join with invitation',
      'scanInvitationQr': 'Scan invitation QR code',
      'pasteInvitationLink': 'Paste invitation link',
      'verifyInvitation': 'Verify invitation',
      'serverAddress': 'Server address',
      'invalidServerAddress':
          'Enter an HTTPS origin without credentials, a path, query or fragment.',
      'saveServerFailed': 'Could not save the server address.',
      'missingTrackSource': 'Source file missing',
      'downloadUpdateAvailable': 'New audio version available',
      'updateDownload': 'Update download',
      'logoutServerUnconfirmed':
          'Server did not confirm logout. Local session was kept; please try again.',
      'sessionsSubtitle':
          'Revoke family device sessions you no longer recognize or use.',
      'cannotConnectDeviceService': 'Unable to Connect to Device Service',
      'checkNetworkRetry':
          'Please check your network connection and try again.',
      'noActiveDevices': 'No Active Devices',
      'noActiveDevicesDesc': 'Newly signed-in devices will appear here.',
      'currentDevice': 'Current Device',
      'lastUsedAt': 'Last used {time}',
      'logoutThisDevice': 'Log out this device',
      'revokeDevice': 'Revoke device',
      'revokeDeviceFailed': 'Unable to revoke this device. Please try again.',
      'logoutAllDevices': 'Log Out All Devices',
      'logoutAllConfirm':
          'Are you sure you want to log out of all devices? This device will also be signed out immediately.',
      'logoutAllFailed':
          'Unable to log out of all devices. Local session was kept.',
    },
    'zh': {
      // Navigation & Core
      'home': '首页',
      'library': '音乐库',
      'search': '搜索',
      'downloads': '下载',
      'settings': '设置',
      'recentlyPlayed': '最近播放',
      'favorites': '我的收藏',
      'tracks': '曲目',
      'artists': '艺术家',
      'albums': '专辑',
      'playlists': '播放列表',
      'nowPlaying': '正在播放',
      'lyrics': '歌词',
      'noLyrics': '暂无歌词',
      'instrumentalTrack': '纯音乐',
      'audioQuality': '音质设置',
      'streamAudioQuality': '在线播放音质',
      'downloadAudioQuality': '下载音质',
      'originalAudio': '原始音质',
      'offlineAudio': '离线音频',
      'downloading': '下载中',
      'downloaded': '已下载',
      'download': '下载',
      'delete': '删除',
      'appearance': '外观',
      'theme': '主题',
      'light': '浅色',
      'dark': '深色',
      'system': '跟随系统',
      'language': '语言',
      'account': '账户',
      'logout': '退出登录',
      'storage': '存储',
      'clearCache': '清除缓存',
      'login': '登录',
      'register': '注册',
      'email': '邮箱',
      'password': '密码',
      'username': '用户名',
      'loginIdentifier': '用户名或邮箱',
      'cancel': '取消',
      'confirm': '确认',
      'save': '保存',
      'close': '关闭',
      'error': '错误',
      'loading': '加载中...',
      'loadingShort': '加载中',
      'noData': '暂无数据',
      'retry': '重试',
      'rememberIdentifier': '记住账号',
      'unknownArtist': '未知艺术家',
      'unknownSong': '未知歌曲',
      'operationFailed': '操作失败，请稍后重试',
      'loadFailed': '加载失败',

      // Auth
      'welcomeBack': '欢迎回来',
      'createAccount': '创建新账号',
      'usernameLengthError': '用户名必须为3-32个字符',
      'identifierRequiredError': '请输入用户名或邮箱',
      'invalidEmailError': '请输入有效邮箱',
      'passwordMinError': '密码至少6个字符',
      'passwordLengthError': '密码必须为6-128个字符',
      'passwordWhitespaceError': '密码不能包含空白字符',
      'noAccountRegister': '没有账号？注册',
      'hasAccountLogin': '已有账号？登录',
      'invalidCredentialsError': '用户名/邮箱或密码错误',
      'emailAlreadyRegisteredError': '邮箱已被注册',
      'tooManyRequestsError': '请求过于频繁，请稍后再试',
      'networkErrorRetry': '网络错误，请稍后重试',

      // Home & Playlists
      'welcome': '欢迎',
      'helloUser': '你好, {name}',
      'homeSubtitle': '开始享受音乐吧',
      'playlistsLoadFailedRetry': '歌单加载失败，点击重试',
      'createPlaylist': '新建歌单',
      'managePlaylist': '管理歌单',
      'editPlaylist': '编辑歌单',
      'playlistDescription': '简介',
      'playlistShared': '向家庭成员公开',
      'reorderPlaylist': '调整曲目顺序',
      'deletePlaylist': '删除歌单',
      'deletePlaylistConfirm': '删除「{name}」？歌单及其中的曲目列表会被移除。',
      'noFavorites': '暂无收藏',
      'noFavoritesDesc': '浏览音乐库并添加喜欢的歌曲',
      'removeFromFavorites': '移出收藏',
      'removedFromFavorites': '已移出收藏',
      'addedToFavorites': '已添加到收藏',
      'unfavorited': '已取消收藏',
      'favoritesLoadFailed': '收藏加载失败',
      'favoritesLoadFailedDesc': '暂时无法读取收藏内容，请稍后重试。',
      'noPlayHistory': '暂无播放记录',
      'noPlayHistoryDesc': '从音乐库挑一首喜欢的歌开始播放',
      'browseLibrary': '进入音乐库',
      'removeFromHistory': '移出播放记录',
      'removedFromHistory': '已移出最近播放',
      'historyLoadFailed': '播放记录加载失败',
      'historyLoadFailedDesc': '暂时无法读取最近播放记录，请稍后重试。',
      'emptyPlaylist': '空歌单',
      'emptyPlaylistEditableDesc': '添加一些歌曲吧',
      'emptyPlaylistReadOnlyDesc': '该公开歌单由 {owner} 管理',
      'otherFamilyMember': '其他家庭成员',
      'removeFromPlaylist': '移出歌单',
      'removedFromPlaylist': '已移出歌单',
      'playlistLoadFailed': '歌单加载失败',
      'playlistLoadFailedDesc': '暂时无法读取歌单内容，请稍后重试。',

      // Library
      'noTracks': '暂无曲目',
      'noTracksDesc': '添加一些音乐到库中',
      'libraryLoadFailed': '音乐库加载失败',
      'libraryLoadFailedDesc': '暂时无法读取音乐库，请检查网络后重试。',
      'noAlbums': '暂无专辑',
      'noAlbumsDesc': '添加音乐后，专辑会自动整理在这里。',
      'albumsLoadFailed': '专辑加载失败',
      'albumsLoadFailedDesc': '暂时无法读取专辑，请稍后重试。',
      'noArtists': '暂无艺术家',
      'noArtistsDesc': '添加音乐后，艺术家会自动整理在这里。',
      'artistsLoadFailed': '艺术家加载失败',
      'artistsLoadFailedDesc': '暂时无法读取艺术家，请稍后重试。',
      'albumNoTracksDesc': '这张专辑暂时没有可播放的曲目。',
      'albumTracksLoadFailed': '专辑曲目加载失败',
      'albumTracksLoadFailedDesc': '暂时无法读取这张专辑的曲目。',
      'artistNoTracksDesc': '这位艺术家暂时没有可播放的曲目。',
      'artistTracksLoadFailed': '艺术家曲目加载失败',
      'artistTracksLoadFailedDesc': '暂时无法读取这位艺术家的曲目。',
      'searchLibraryHint': '搜索音乐库...',
      'viewAllResults': '查看全部',
      'refresh': '刷新',
      'noResults': '未找到结果',
      'searchFailed': '搜索失败',

      // Search
      'searchSongsHint': '搜索歌曲...',
      'searchSongs': '搜索歌曲',
      'searchSongsDesc': '输入关键词搜索音乐库中的歌曲',
      'noResultsForQuery': '没有找到 "{query}" 相关的歌曲',
      'clearFilter': '清除筛选',
      'searchFailedDesc': '暂时无法完成搜索，请稍后重试。',

      // Downloads
      'openDownloadFolder': '打开下载文件夹',
      'cannotOpenDownloadFolder': '无法打开下载文件夹',
      'noDownloadTasks': '暂无下载任务',
      'noDownloadTasksDesc': '在音乐库中选择歌曲下载',
      'downloadStatusEnqueued': '等待中',
      'downloadStatusRunning': '下载中',
      'downloadStatusPaused': '已暂停',
      'downloadStatusComplete': '已完成',
      'downloadStatusFailed': '下载失败',
      'noDownloadedMusic': '暂无已下载音乐',
      'noDownloadedMusicDesc': '在音乐库中点击歌曲右侧的“...”菜单选择下载',
      'cannotPlayDownloadedTrack': '无法播放已下载歌曲',
      'cannotRevealInFolder': '无法在文件夹中显示歌曲',
      'downloadsLoadFailed': '下载内容加载失败',
      'downloadsLoadFailedDesc': '暂时无法读取已下载音乐，请稍后重试。',
      'deleteDownload': '删除下载',
      'confirmDeleteDownload': '确定要删除已下载的“{title}”吗？',
      'deletedDownloadFile': '已删除下载文件',
      'deleteDownloadFailed': '删除下载文件失败',
      'revealInFolder': '在文件夹中显示',
      'savedInApp': '已保存在应用内',

      // Player, Lyrics, Queue, Options, Dialogs
      'playlistNoTracks': '歌单暂无歌曲',
      'playlistLoadFailedRetry': '歌单加载失败，请重试',
      'nothingPlaying': '暂无播放',
      'nothingPlayingDesc': '从音乐库选择一首歌，开启沉浸式播放。',
      'openLibrary': '打开音乐库',
      'recordView': '唱片视图',
      'lyricsView': '歌词视图',
      'favorite': '收藏',
      'unfavorite': '取消收藏',
      'pushUpClosePlaylists': '上推收起歌单',
      'releaseOpenPlaylists': '释放打开歌单',
      'pullDownSwitchPlaylists': '下拉切换歌单',
      'addedToDownloadQueue': '已添加到下载队列',
      'copiedTrackInfo': '已复制歌曲信息',
      'share': '分享',
      'volume': '音量',
      'mute': '静音',
      'unmute': '取消静音',
      'play': '播放',
      'pause': '暂停',
      'previousTrack': '上一首',
      'nextTrack': '下一首',
      'cannotPlayNext': '无法播放下一首',
      'playMode': '播放模式',
      'playModeSequenceTooltip': '播放模式：顺序播放',
      'playModeShuffleTooltip': '播放模式：随机播放',
      'playModeSingleTooltip': '播放模式：单曲循环',
      'playModeSequence': '列表播放',
      'playModeShuffle': '随机模式',
      'playModeSingle': '单曲循环',
      'selectedSuffix': '{label}，已选择',
      'playQueue': '播放队列',
      'currentPlayQueue': '当前播放队列',
      'playQueueCount': '播放队列 ({count})',
      'clearQueue': '清空队列',
      'clearQueueTitle': '清空播放队列',
      'clearQueueConfirm': '确定要清空当前播放队列吗？',
      'clear': '清空',
      'hideLyrics': '收起歌词',
      'showLyrics': '显示歌词',
      'noLyricsDesc': '这首歌暂时没有可用歌词。',
      'lyricsLoadFailed': '歌词加载失败',
      'lyricsLoadFailedDesc': '暂时无法读取歌词，请稍后重试。',
      'cannotSeekPlayback': '无法跳转播放位置，请重试',
      'seekToLyric': '跳转播放：{text}',
      'playFromHere': '从此处播放',
      'playFromHereLyric': '从此处播放：{text}',
      'playNextInQueue': '下一首播放',
      'addedToPlayNext': '已添加到下一首播放',
      'addToQueue': '加入播放队列',
      'addedToQueue': '已加入播放队列',
      'addToPlaylist': '加入歌单',
      'downloadingEllipsis': '下载中...',
      'alreadyDownloadedLocally': '该歌曲已下载到本地',
      'alreadyDownloading': '该歌曲正在下载中',
      'addToPlaylistTitle': '添加到歌单',
      'chooseDestination': '选择保存位置',
      'addedToPlaylistName': '已添加到 {name}',
      'addFailed': '添加失败，请稍后重试',
      'playlistsLoadFailedShort': '歌单加载失败，请稍后重试',
      'createPlaylistSubtitle': '为喜欢的音乐留一个专属位置',
      'playlistNameLabel': '歌单名称',
      'playlistNameHint': '例如：周末公路音乐',
      'playlistNameHelper': '最多 50 个字符',
      'playlistNameRequired': '请输入歌单名称',
      'createPlaylistFailed': '创建失败，请检查网络后重试',
      'creating': '创建中',
      'createPlaylistAction': '创建歌单',
      'playAll': '播放全部',
      'trackCountSongs': '{count} 首歌曲',
      'trackCountShort': '{count} 首',
      'selectPlaylist': '选择歌单',
      'previousPlaylist': '上一个歌单',
      'nextPlaylist': '下一个歌单',
      'noPlaylists': '暂无歌单',
      'noPlaylistsDesc': '创建歌单后，可以在这里快速切换播放来源。',
      'playlistsDrawerLoadFailedDesc': '暂时无法读取歌单，请稍后重试。',
      'playPlaylistTooltip': '播放歌单 {name}',
      'playlistSemantic': '歌单：{name}',
      'currentPlayingPlaylist': '当前播放歌单',
      'emptyQueue': '播放队列为空',
      'emptyQueueDesc': '开始播放音乐后，接下来的歌曲会出现在这里。',
      'foldedQueueCurrentTrack': '当前歌曲：{title}，点击播放',
      'foldedQueueTrack': '歌曲：{title}，点击播放',

      // Settings & Sessions
      'downloadLocation': '下载位置',
      'inAppStorage': '应用内存储',
      'changeLocation': '更改位置',
      'openFolder': '打开文件夹',
      'resetToDefault': '恢复默认',
      'clearCacheSubtitle': '释放图片与封面缓存',
      'cacheCleared': '缓存已清除',
      'loginDevices': '登录设备',
      'loginDevicesSubtitle': '查看并撤销家庭设备会话',
      'about': '关于',
      'version': '版本',
      'confirmLogoutTitle': '确认退出',
      'confirmLogoutContent': '确定要退出登录吗？',
      'logoutAction': '退出',
      'logoutOrSwitchServer': '退出登录 / 切换服务器',
      'logoutOfflineConfirmContent': '当前无法连接服务器。本地退出将清除本机会话，以便切换服务器或重新登录。',
      'retryConnection': '重试连接',
      'changePassword': '修改密码',
      'changePasswordHint': '修改后，其他设备将退出登录。',
      'currentPassword': '当前密码',
      'newPassword': '新密码',
      'passwordChanged': '密码已修改',
      'deleteAccount': '删除账号',
      'deleteAccountSubtitle': '永久删除此账号及本机离线数据',
      'accountDeleted': '账号已删除',
      'joinWithInvitation': '使用邀请加入',
      'scanInvitationQr': '扫描邀请二维码',
      'pasteInvitationLink': '粘贴邀请链接',
      'verifyInvitation': '验证邀请',
      'serverAddress': '服务器地址',
      'invalidServerAddress': '请输入 HTTPS 服务器地址，且不含凭据、路径、参数或片段。',
      'saveServerFailed': '无法保存服务器地址。',
      'missingTrackSource': '源文件已缺失',
      'downloadUpdateAvailable': '音频有新版',
      'updateDownload': '重新下载新版',
      'logoutServerUnconfirmed': '服务器未确认注销，本机会话已保留，请重试',
      'sessionsSubtitle': '撤销不认识或不再使用的家庭设备会话。',
      'cannotConnectDeviceService': '无法连接设备服务',
      'checkNetworkRetry': '请检查网络连接后重试。',
      'noActiveDevices': '暂无活跃设备',
      'noActiveDevicesDesc': '新的登录设备会显示在这里。',
      'currentDevice': '当前设备',
      'lastUsedAt': '最近使用 {time}',
      'logoutThisDevice': '退出本机',
      'revokeDevice': '撤销设备',
      'revokeDeviceFailed': '无法撤销该设备，请稍后重试',
      'logoutAllDevices': '退出所有设备',
      'logoutAllConfirm': '确定要退出所有设备的登录状态吗？当前设备也会立即退出登录。',
      'logoutAllFailed': '无法退出所有设备，本机会话已保留',
    },
  };

  String get(String key) {
    final langCode = locale.languageCode;
    return _localizedValues[langCode]?[key] ??
        _localizedValues['en']?[key] ??
        key;
  }

  String format(String key, Map<String, String> params) {
    var result = get(key);
    for (final entry in params.entries) {
      result = result.replaceAll('{${entry.key}}', entry.value);
    }
    return result;
  }

  String get home => get('home');
  String get library => get('library');
  String get search => get('search');
  String get downloads => get('downloads');
  String get settings => get('settings');
  String get tracks => get('tracks');
  String get artists => get('artists');
  String get albums => get('albums');
  String get playlists => get('playlists');
  String get login => get('login');
  String get logout => get('logout');
  String get theme => get('theme');
  String get language => get('language');
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => ['en', 'zh'].contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(AppLocalizations(locale));

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

/// Locale provider with persistence
@riverpod
class AppLocale extends _$AppLocale {
  static const _key = 'locale';

  @override
  Locale build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    if (prefs != null) {
      final stored = prefs.getString(_key) ?? 'zh';
      return stored == 'en'
          ? const Locale('en', 'US')
          : const Locale('zh', 'CN');
    }
    unawaited(_loadLocale());
    return const Locale('zh', 'CN');
  }

  Future<void> _loadLocale() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final stored = prefs.getString(_key) ?? 'zh';
      state = stored == 'en'
          ? const Locale('en', 'US')
          : const Locale('zh', 'CN');
    } catch (_) {
      // Safe fallback when SharedPreferences channel is unavailable in tests.
    }
  }

  Future<void> setLocale(Locale locale) async {
    state = locale;
    final prefs =
        ref.read(sharedPreferencesProvider) ??
        await SharedPreferences.getInstance();
    await prefs.setString(_key, locale.languageCode);
  }

  void toggleLocale() {
    if (state.languageCode == 'zh') {
      setLocale(const Locale('en', 'US'));
    } else {
      setLocale(const Locale('zh', 'CN'));
    }
  }
}
