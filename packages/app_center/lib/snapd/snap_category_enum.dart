import 'package:app_center/l10n.dart';
import 'package:flutter/widgets.dart';
import 'package:snapd/snapd.dart';
import 'package:yaru/icons.dart';

extension SnapCategoryX on SnapCategory {
  SnapCategoryEnum get categoryEnum => name.toSnapCategoryEnum();
}

extension StringX on String {
  SnapCategoryEnum toSnapCategoryEnum() => SnapCategoryEnum.values.byName(
    replaceAllMapped(
      RegExp('-(.)'),
      (match) => match[1]!.toUpperCase(),
    ),
  );
}

enum SnapCategoryEnum {
  artAndDesign,
  booksAndReference,
  development,
  devicesAndIot,
  education,
  entertainment,
  featured,
  finance,
  gameDev,
  gameEmulators,
  games,
  gnomeGames,
  kdeGames,
  gameLaunchers,
  gameContentCreation,
  healthAndFitness,
  musicAndAudio,
  newsAndWeather,
  personalisation,
  photoAndVideo,
  productivity,
  science,
  security,
  serverAndCloud,
  social,
  utilities,
  unknown,
  ubuntuDesktop;

  bool get hidden => [
    gameDev,
    gameEmulators,
    gnomeGames,
    kdeGames,
    gameLaunchers,
    gameContentCreation,
    unknown,
    ubuntuDesktop,
  ].contains(this);

  String get categoryName => name.replaceAllMapped(
    RegExp('[A-Z]'),
    (match) => '-${match[0]!.toLowerCase()}',
  );

  List<String>? get featuredSnapNames => switch (this) {
    development => ['code', 'postman', 'phpstorm'],
    games => ['steam', 'discord', 'mc-installer', '0ad'],
    productivity => ['chromium', 'wekan', 'firefox'],
    ubuntuDesktop => [
      'libreoffice',
      'thunderbird',
      'shotwell',
      'transmission',
      'cheese',
      'remmina',
      'gnome-calendar',
      'gnome-mahjongg',
      'gnome-mines',
      'gnome-sudoku',
    ],
    gameDev => ['godot', 'blender', 'gimp', 'krita', 'inkscape'],
    gameEmulators => [
      'retroarch',
      'dolphin-emulator',
      'citra-emu',
      'ppsspp-emu',
      'yuzu',
      'mupen64plus-gui',
      'dosbox-x',
      'mame',
      'mgba',
      'rpcs3-emu',
    ],
    gnomeGames => [
      'gnome-sudoku',
      'gnome-mahjongg',
      'gnome-2048',
      'gnome-mines',
      'gnome-chess',
      'gnome-klotski',
      'gnome-tetravex',
      'gnome-robots',
      'gnome-nibbles',
      'gnome-hitori',
      'five-or-more',
      'quadrapassel',
    ],
    kdeGames => [
      'bomber',
      'granatier',
      'kapman',
      'kblocks',
      'kbounce',
      'kbreakout',
      'kgoldrunner',
      'kolf',
      'kollision',
      'kspaceduel',
      'atlantik',
      'bovo',
      'kajongg',
      'kblackbox',
      'kfourinline',
      'kigo',
      'kiriki',
      'kmahjongg',
      'knights',
      'kreversi',
      'kshisen',
      'ksquares',
      'kpat',
      'lskat',
      'blinken',
      'gcompris',
      'kanagram',
      'khangman',
      'ktuberling',
      'kdiamond',
      'ksudoku',
      'kubrick',
      'palapeli',
      'picmi',
      'katomic',
      'killbots',
      'kjumpingcube',
      'klickety',
      'kmines',
      'knetwalk',
      'klines',
      'konquest',
      'ksirk',
      'knavalbattle',
    ],
    gameLaunchers => [
      'steam',
      'heroic',
    ],
    gameContentCreation => [
      'discord',
      'obs-studio',
      'kdenlive',
    ],
    _ => null,
  };

  String localize(AppLocalizations l10n) => switch (this) {
    artAndDesign => l10n.snapCategoryArtAndDesign,
    booksAndReference => l10n.snapCategoryBooksAndReference,
    development => l10n.snapCategoryDevelopment,
    devicesAndIot => l10n.snapCategoryDevicesAndIot,
    education => l10n.snapCategoryEducation,
    entertainment => l10n.snapCategoryEntertainment,
    featured => l10n.snapCategoryFeatured,
    finance => l10n.snapCategoryFinance,
    games => l10n.snapCategoryGames,
    gameDev => l10n.snapCategoryGameDev,
    gameEmulators => l10n.snapCategoryGameEmulators,
    gnomeGames => l10n.snapCategoryGnomeGames,
    kdeGames => l10n.snapCategoryKdeGames,
    gameLaunchers => l10n.snapCategoryGameLaunchers,
    gameContentCreation => l10n.snapCategoryGameContentCreation,
    healthAndFitness => l10n.snapCategoryHealthAndFitness,
    musicAndAudio => l10n.snapCategoryMusicAndAudio,
    newsAndWeather => l10n.snapCategoryNewsAndWeather,
    personalisation => l10n.snapCategoryPersonalisation,
    photoAndVideo => l10n.snapCategoryPhotoAndVideo,
    productivity => l10n.snapCategoryProductivity,
    science => l10n.snapCategoryScience,
    security => l10n.snapCategorySecurity,
    serverAndCloud => l10n.snapCategoryServerAndCloud,
    social => l10n.snapCategorySocial,
    ubuntuDesktop => l10n.snapCategoryUbuntuDesktop,
    utilities => l10n.snapCategoryUtilities,
    _ => name,
  };

  String description(AppLocalizations l10n) => switch (this) {
    artAndDesign => l10n.snapCategoryArtAndDesignDescription,
    booksAndReference => l10n.snapCategoryBooksAndReferenceDescription,
    development => l10n.snapCategoryDevelopmentDescription,
    devicesAndIot => l10n.snapCategoryDevicesAndIotDescription,
    education => l10n.snapCategoryEducationDescription,
    entertainment => l10n.snapCategoryEntertainmentDescription,
    featured => l10n.snapCategoryFeaturedDescription,
    finance => l10n.snapCategoryFinanceDescription,
    games => l10n.snapCategoryGamesDescription,
    healthAndFitness => l10n.snapCategoryHealthAndFitnessDescription,
    musicAndAudio => l10n.snapCategoryMusicAndAudioDescription,
    newsAndWeather => l10n.snapCategoryNewsAndWeatherDescription,
    personalisation => l10n.snapCategoryPersonalisationDescription,
    photoAndVideo => l10n.snapCategoryPhotoAndVideoDescription,
    productivity => l10n.snapCategoryProductivityDescription,
    science => l10n.snapCategoryScienceDescription,
    security => l10n.snapCategorySecurityDescription,
    serverAndCloud => l10n.snapCategoryServerAndCloudDescription,
    social => l10n.snapCategorySocialDescription,
    utilities => l10n.snapCategoryUtilitiesDescription,
    gameDev ||
    gameEmulators ||
    gnomeGames ||
    kdeGames ||
    gameLaunchers ||
    gameContentCreation ||
    unknown ||
    ubuntuDesktop => '',
  };

  String slogan(AppLocalizations l10n) => switch (this) {
    artAndDesign => l10n.snapCategoryArtAndDesignSlogan,
    development => l10n.snapCategoryDevelopmentSlogan,
    featured => l10n.snapCategoryFeaturedSlogan,
    games => l10n.snapCategoryGamesSlogan,
    gameDev => l10n.snapCategoryGameDevSlogan,
    gameEmulators => l10n.snapCategoryGameEmulatorsSlogan,
    gnomeGames => l10n.snapCategoryGnomeGamesSlogan,
    kdeGames => l10n.snapCategoryKdeGamesSlogan,
    gameLaunchers => l10n.snapCategoryGameLaunchersSlogan,
    gameContentCreation => l10n.snapCategoryGameContentCreationSlogan,
    productivity => l10n.snapCategoryProductivitySlogan,
    ubuntuDesktop => l10n.snapCategoryUbuntuDesktopSlogan,
    _ => '',
  };

  String buttonLabel(AppLocalizations l10n) => switch (this) {
    productivity => l10n.snapCategoryProductivityButtonLabel,
    artAndDesign => l10n.snapCategoryArtAndDesignButtonLabel,
    _ => l10n.snapCategoryDefaultButtonLabel,
  };

  IconData icon(bool selected) => switch (this) {
    artAndDesign =>
      selected ? YaruIcons.rule_and_pen_filled : YaruIcons.rule_and_pen,
    booksAndReference => selected ? YaruIcons.book_filled : YaruIcons.book,
    development => selected ? YaruIcons.wrench_filled : YaruIcons.wrench,
    devicesAndIot => selected ? YaruIcons.chip_filled : YaruIcons.chip,
    education => selected ? YaruIcons.education_filled : YaruIcons.education,
    entertainment =>
      selected ? YaruIcons.television_filled : YaruIcons.television,
    featured => selected ? YaruIcons.star_filled : YaruIcons.star,
    finance => YaruIcons.calculator,
    games => selected ? YaruIcons.games_filled : YaruIcons.games,
    healthAndFitness => selected ? YaruIcons.health_filled : YaruIcons.health,
    musicAndAudio => YaruIcons.headphones,
    newsAndWeather => selected ? YaruIcons.storm_filled : YaruIcons.storm,
    personalisation =>
      selected
          ? YaruIcons.desktop_appearance_filled
          : YaruIcons.desktop_appearance,
    photoAndVideo =>
      selected ? YaruIcons.camera_photo_filed : YaruIcons.camera_photo,
    productivity => selected ? YaruIcons.clock_filled : YaruIcons.clock,
    science => selected ? YaruIcons.beaker_filled : YaruIcons.beaker,
    security => selected ? YaruIcons.shield_filled : YaruIcons.shield,
    serverAndCloud => selected ? YaruIcons.cloud_filled : YaruIcons.cloud,
    social => selected ? YaruIcons.chat_text_filled : YaruIcons.chat_text,
    utilities =>
      selected ? YaruIcons.swiss_knife_filled : YaruIcons.swiss_knife,
    _ => YaruIcons.application,
  };

  // TODO: map remaining categories to colors once the design is ready
  List<Color> get bannerColors => switch (this) {
    artAndDesign => _kBannerColors[4],
    development => _kBannerColors[9],
    featured => _kBannerColors[3],
    productivity => _kBannerColors[4],
    gameDev => _kBannerColors[1],
    gameEmulators => _kBannerColors[2],
    gnomeGames => _kBannerColors[3],
    kdeGames => _kBannerColors[4],
    gameLaunchers => _kBannerColors[5],
    gameContentCreation => _kBannerColors[6],
    _ => _kBannerColors[0],
  };
}

const _kBannerColors = [
  [
    Color(0xff320a39),
    Color(0xff0a737e),
  ],
  [
    Color(0xff280684),
    Color(0xff21bdb8),
  ],
  [
    Color(0xff082435),
    Color(0xff297068),
  ],
  [
    Color(0xff271658),
    Color(0xff3be173),
  ],
  [
    Color(0xff12224b),
    Color(0xffd27ed9),
  ],
  [
    Color(0xff000594),
    Color(0xffff9bb3),
  ],
  [
    Color(0xff360050),
    Color(0xffe13b95),
  ],
  [
    Color(0xff30001a),
    Color(0xfff90c71),
  ],
  [
    Color(0xff700045),
    Color(0xffe95420),
  ],
  [
    Color(0xffb41601),
    Color(0xfffeac0c),
  ],
];
