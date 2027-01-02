// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get runIdleActivityTitle => 'Activité';

  @override
  String get runIdleOptions => 'Options';

  @override
  String runIdleOptionsSet(String items) {
    return 'Options. Actif : $items';
  }

  @override
  String get runIdleTodaysWorkout => 'Séance du jour';

  @override
  String get runIdleGuidedRunHint => 'Une voix vous guide pendant la course';

  @override
  String get runIdleRaceStrategyHint =>
      'Allures cibles pour une distance de course';

  @override
  String get runIdleLiveLinkHint =>
      'Quelqu\'un peut suivre cette sortie en direct';

  @override
  String get clubInviteEnterCodeError =>
      'Saisissez le code d\'invitation de votre lien.';

  @override
  String get clubInviteJoinedBanner => 'Vous avez rejoint le club.';

  @override
  String get clubInviteTitle => 'Rejoindre un club';

  @override
  String get clubInviteIntro =>
      'Collez le lien ou le code d\'invitation que l\'administrateur du club vous a communiqué.';

  @override
  String get clubInviteCodeLabel => 'Code d\'invitation';

  @override
  String get clubInviteJoinButton => 'Rejoindre';

  @override
  String get clubWaiverTitle => 'Une dernière chose avant de rejoindre le club';

  @override
  String get clubWaiverBody =>
      'Ce club demande à chaque membre de reconnaître les risques physiques de la course en groupe avant de le rejoindre.';

  @override
  String get clubWaiverAck =>
      'Je comprends les risques physiques de la course en groupe et participe à mes propres risques.';

  @override
  String get clubWaiverAccept => 'Accepter et rejoindre';

  @override
  String recapShareHeadline(Object year) {
    return 'Mon année $year en course :';
  }

  @override
  String recapShareTotals(Object total, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return '$total sur $_temp0';
  }

  @override
  String recapShareLongestRun(Object distance) {
    return 'Course la plus longue : $distance';
  }

  @override
  String recapShareBestStreak(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours',
      one: '$days jour',
    );
    return 'Meilleure série : $_temp0';
  }

  @override
  String recapShareSubject(Object year) {
    return 'Bilan $year';
  }

  @override
  String recapMonthShareHeadline(Object period) {
    return 'Mon $period en course :';
  }

  @override
  String recapMonthShareSubject(Object period) {
    return 'Bilan $period';
  }

  @override
  String get recapTitle => 'Année en course';

  @override
  String get recapMonthTitle => 'Mois en course';

  @override
  String get recapPeriodYear => 'Année';

  @override
  String get recapPeriodMonth => 'Mois';

  @override
  String get recapShareTooltip => 'Partager le bilan';

  @override
  String get recapPublishAndShare => 'Publier et partager le lien';

  @override
  String get recapPublishFailed => 'Impossible de publier le récap. Réessayez.';

  @override
  String get recapPrevYear => 'Année précédente';

  @override
  String get recapNextYear => 'Année suivante';

  @override
  String get recapPrevMonth => 'Mois précédent';

  @override
  String get recapNextMonth => 'Mois suivant';

  @override
  String recapNoRunsForPeriod(Object period) {
    return 'Aucune course à récapituler pour $period.';
  }

  @override
  String recapNoRunsYetInPeriod(Object period) {
    return 'Aucune course en $period pour l\'instant. Enregistrez-en une pour voir votre bilan.';
  }

  @override
  String recapAcrossRuns(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'sur $count courses',
      one: 'sur $count course',
    );
    return '$_temp0';
  }

  @override
  String get recapLongestRunLabel => 'Course la plus longue';

  @override
  String get recapBestStreakLabel => 'Meilleure série';

  @override
  String recapStreakDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours',
      one: '$days jour',
    );
    return '$_temp0';
  }

  @override
  String get recapTopWeekLabel => 'Meilleure semaine';

  @override
  String get recapUniqueRoutesLabel => 'Itinéraires uniques';

  @override
  String get recapEarliestStartLabel => 'Départ le plus tôt';

  @override
  String get recapLatestStartLabel => 'Départ le plus tard';

  @override
  String get recapParkCoursesLabel => 'Parcours de parc';

  @override
  String recapParkCoursesSub(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'dans $n parcs',
      one: 'dans $n parc',
    );
    return '$_temp0';
  }

  @override
  String get recapParksHeading => 'Les parcs où vous avez couru';

  @override
  String recapParkCourseCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n parcours',
      one: '$n parcours',
    );
    return '$_temp0';
  }

  @override
  String get routePickerTitle => 'Choisir un parcours';

  @override
  String get routePickerNoRoute => 'Aucun parcours';

  @override
  String get routePickerSearchHint => 'Rechercher des parcours par nom…';

  @override
  String get routePickerEmptyNoRoutes =>
      'Aucun parcours enregistré pour l\'instant';

  @override
  String routePickerEmptyNoMatch(Object query) {
    return 'Aucun parcours ne correspond à « $query »';
  }

  @override
  String get routePickerStarredHeader => 'Favoris';

  @override
  String get routePickerBookmarkedHeader => 'Signets';

  @override
  String get routePickerLineFailed =>
      'Impossible de charger cet itinéraire. Vérifiez votre connexion et réessayez.';

  @override
  String get routePickerAllRoutesHeader => 'Tous les parcours';

  @override
  String importStatusImported(int count, Object label) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses importées',
      one: '$count course importée',
    );
    return '$_temp0 depuis $label';
  }

  @override
  String importStatusImportedWithErrors(int count, int errors) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses importées',
      one: '$count course importée',
    );
    return '$_temp0 ($errors en échec)';
  }

  @override
  String importStatusNoGpsNote(Object base, Object label) {
    return '$base. $label ne contient pas de données d\'itinéraire, ces courses n\'ont donc pas de carte.';
  }

  @override
  String importHealthRequestingPermission(Object label) {
    return 'Demande d\'autorisation $label…';
  }

  @override
  String importHealthPermissionDenied(Object label) {
    return 'Autorisation $label refusée';
  }

  @override
  String get importHealthReadingWorkouts => 'Lecture des séances…';

  @override
  String importHealthFailed(Object label, Object error) {
    return 'Échec de l\'import $label : $error';
  }

  @override
  String get importStatusSavingLocally => 'Enregistrement local…';

  @override
  String importStatusSkippedDuplicates(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count doublons ignorés, déjà importés',
      one: '$count doublon ignoré, déjà importé',
    );
    return '$_temp0 depuis une autre source';
  }

  @override
  String importStatusAlreadyHere(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses étaient déjà là et ont été ignorées.',
      one: '$count course était déjà là et a été ignorée.',
    );
    return '$_temp0';
  }

  @override
  String importStatusSavedProgress(Object done, Object total) {
    return '$done sur $total enregistrées localement';
  }

  @override
  String get importStatusSyncingToCloud => 'Synchronisation vers le cloud…';

  @override
  String importStatusSyncProgress(Object done, Object total) {
    return '$done sur $total synchronisées';
  }

  @override
  String get importStatusReadingCsv => 'Lecture du CSV…';

  @override
  String importCsvFailed(Object error) {
    return 'Échec de l\'import CSV : $error';
  }

  @override
  String get importFileUnreadable => 'Ce fichier n\'est pas au format attendu.';

  @override
  String get importAccountChanged =>
      'Le compte connecté a changé pendant l\'importation, qui s\'est donc arrêtée. Les courses déjà enregistrées restent sur le premier compte. Pour ajouter les autres, connectez-vous à ce compte et relancez l\'importation.';

  @override
  String get importRefusedNotStravaExport =>
      'Ce n\'est pas un export Strava : il ne contient pas de fichier activities.csv.';

  @override
  String get importRefusedColumnsMissing =>
      'Il manque à la liste d\'activités de cet export les colonnes nécessaires.';

  @override
  String get importRefusedNotBackup =>
      'Ce n\'est pas une sauvegarde créée par cette application.';

  @override
  String get importRefusedGpxDownload =>
      'Ce zip est un téléchargement GPX destiné à d\'autres applis de course et ne peut pas être restauré ici. Utilisez plutôt un téléchargement Tout ou une sauvegarde complète.';

  @override
  String get importRefusedBackupTooNew =>
      'Cette sauvegarde a été créée par une version plus récente de l\'application. Mettez l\'application à jour, puis restaurez-la.';

  @override
  String get importRefusedFileTooLarge =>
      'Ce fichier contient un élément trop volumineux pour être ouvert.';

  @override
  String get importStatusRestoringBackup => 'Restauration de la sauvegarde…';

  @override
  String importStatusBackupRestored(int runs, int tracks, int routes) {
    String _temp0 = intl.Intl.pluralLogic(
      runs,
      locale: localeName,
      other: '$runs courses',
      one: '$runs course',
      zero: 'aucune course',
    );
    String _temp1 = intl.Intl.pluralLogic(
      tracks,
      locale: localeName,
      other: '$tracks traces',
      one: '$tracks trace',
      zero: 'aucune trace',
    );
    String _temp2 = intl.Intl.pluralLogic(
      routes,
      locale: localeName,
      other: '$routes itinéraires',
      one: '$routes itinéraire',
      zero: 'aucun itinéraire',
    );
    return 'Restauration : $_temp0 · $_temp1 · $_temp2';
  }

  @override
  String restoreLogsDone(int gym, int food) {
    String _temp0 = intl.Intl.pluralLogic(
      gym,
      locale: localeName,
      other: '$gym séances de salle',
      one: '$gym séance de salle',
    );
    String _temp1 = intl.Intl.pluralLogic(
      food,
      locale: localeName,
      other: '$food entrées de repas',
      one: '$food entrée de repas',
    );
    return 'Restauration : $_temp0 et $_temp1.';
  }

  @override
  String importBackupFailed(Object error) {
    return 'Échec de la restauration de la sauvegarde : $error';
  }

  @override
  String get importStatusReadingExport => 'Lecture de l\'export…';

  @override
  String importStravaReading(int done, int total, int added) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total activités lues',
      one: '$total activité lue',
    );
    return '$done sur $_temp0. $added ajoutées pour l\'instant.';
  }

  @override
  String importStravaUploading(int done, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total courses envoyées',
      one: '$total course envoyée',
    );
    return '$done sur $_temp0.';
  }

  @override
  String get importStravaCanLeave =>
      'Vous pouvez quitter cet écran et utiliser l\'app. Si l\'app se ferme, l\'import reprend à sa prochaine ouverture.';

  @override
  String get importStravaStopped =>
      'L\'import s\'est arrêté avant la fin. Ce qui a été ajouté est conservé. Choisissez à nouveau le fichier pour récupérer le reste.';

  @override
  String importResultAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses ajoutées',
      one: '$count course ajoutée',
    );
    return '$_temp0';
  }

  @override
  String importResultDates(Object first, Object last) {
    return 'Du $first au $last';
  }

  @override
  String importResultAlreadyHere(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count étaient déjà là',
      one: '$count était déjà là',
    );
    return '$_temp0';
  }

  @override
  String importResultLeftOut(Object kinds) {
    return 'Laissées de côté : $kinds. Seules les courses, marches et randonnées sont importées.';
  }

  @override
  String importLeftOutRide(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sorties à vélo',
      one: '$count sortie à vélo',
    );
    return '$_temp0';
  }

  @override
  String importLeftOutSwim(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count séances de natation',
      one: '$count séance de natation',
    );
    return '$_temp0';
  }

  @override
  String importLeftOutGym(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count séances de salle',
      one: '$count séance de salle',
    );
    return '$_temp0';
  }

  @override
  String importLeftOutYoga(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count séances de yoga ou Pilates',
      one: '$count séance de yoga ou Pilates',
    );
    return '$_temp0';
  }

  @override
  String importLeftOutSnow(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count activités de neige ou de glace',
      one: '$count activité de neige ou de glace',
    );
    return '$_temp0';
  }

  @override
  String importLeftOutWater(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count activités nautiques',
      one: '$count activité nautique',
    );
    return '$_temp0';
  }

  @override
  String importLeftOutOther(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count autres activités',
      one: '$count autre activité',
    );
    return '$_temp0';
  }

  @override
  String importResultPhotos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos n\'ont pas été importées',
      one: '$count photo n\'a pas été importée',
    );
    return '$_temp0';
  }

  @override
  String importResultToUpload(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses sont sur ce téléphone et restent à envoyer. L\'envoi se fait tout seul dès que vous êtes connecté et en ligne.',
      one:
          '$count course est sur ce téléphone et reste à envoyer. L\'envoi se fait tout seul dès que vous êtes connecté et en ligne.',
    );
    return '$_temp0';
  }

  @override
  String importResultFilledMaps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Cartes ajoutées à $count courses qui n\'en avaient pas',
      one: 'Carte ajoutée à $count course qui n\'en avait pas',
    );
    return '$_temp0';
  }

  @override
  String importResultShownMaps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'D\'autres personnes peuvent voir $count courses qui ont maintenant une carte, et donc aussi ces cartes',
      one:
          'D\'autres personnes peuvent voir $count course qui a maintenant une carte, et donc aussi cette carte',
    );
    return '$_temp0. Vos zones de confidentialité sont appliquées. Vous pouvez changer qui voit une course sur sa page.';
  }

  @override
  String importResultMissingMaps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses sont là sans leur carte. Choisissez à nouveau le même fichier pour les ajouter.',
      one:
          '$count course est là sans sa carte. Choisissez à nouveau le même fichier pour l\'ajouter.',
    );
    return '$_temp0';
  }

  @override
  String importResultFilledPhotos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos manquantes ajoutées',
      one: '$count photo manquante ajoutée',
    );
    return '$_temp0';
  }

  @override
  String importResultMissingPhotos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Il manque des photos à $count courses. Choisissez à nouveau le même fichier pour les ajouter.',
      one:
          'Il manque des photos à $count course. Choisissez à nouveau le même fichier pour les ajouter.',
    );
    return '$_temp0';
  }

  @override
  String importResultPhotosHeld(int count, String action) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses ont des photos en attente, car leurs cartes sont trop volumineuses pour être enregistrées dans votre compte. Ouvrez chaque course et touchez « $action ». Choisissez ensuite à nouveau le même fichier pour ajouter leurs photos.',
      one:
          '$count course a des photos en attente, car sa carte est trop volumineuse pour être enregistrée dans votre compte. Ouvrez la course et touchez « $action ». Choisissez ensuite à nouveau le même fichier pour ajouter ses photos.',
    );
    return '$_temp0';
  }

  @override
  String importResultUnreadableMaps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses sont là sans leur carte, car leurs fichiers dans l\'archive n\'ont pas pu être lus.',
      one:
          '$count course est là sans sa carte, car son fichier dans l\'archive n\'a pas pu être lu.',
    );
    return '$_temp0';
  }

  @override
  String importResultUnfitMaps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses sont là sans leur carte, car la trace GPS du fichier ne correspondait pas au temps ou à la distance de la course.',
      one:
          '$count course est là sans sa carte, car la trace GPS du fichier ne correspondait pas au temps ou à la distance de la course.',
    );
    return '$_temp0';
  }

  @override
  String importResultSharedMaps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses gardent des cartes plus courtes que celles du fichier, car d\'autres personnes peuvent voir les courses. Pour avoir les cartes entières, rendez les courses visibles par vous seul et choisissez à nouveau le fichier. Si un coach est associé à votre compte, il peut aussi voir vos courses.',
      one:
          '$count course garde une carte plus courte que celle du fichier, car d\'autres personnes peuvent voir la course. Pour avoir la carte entière, rendez la course visible par vous seul et choisissez à nouveau le fichier. Si un coach est associé à votre compte, il peut aussi voir vos courses.',
    );
    return '$_temp0';
  }

  @override
  String importResultTooLargeMaps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses sont là, mais leurs cartes sont trop volumineuses pour être enregistrées dans votre compte. Choisir à nouveau le fichier n\'y changera rien.',
      one:
          '$count course est là, mais sa carte est trop volumineuse pour être enregistrée dans votre compte. Choisir à nouveau le fichier n\'y changera rien.',
    );
    return '$_temp0';
  }

  @override
  String get importResultUnreadableMapsShow => 'Afficher ces courses';

  @override
  String importResultUnreadableMapsMore(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count autres ne sont pas listées.',
      one: '$count autre n\'est pas listée.',
    );
    return '$_temp0';
  }

  @override
  String get importResultPrivate =>
      'Vous seul voyez les courses importées. Vous pouvez en partager une depuis sa page.';

  @override
  String get importResultSeeRuns => 'Voir vos courses';

  @override
  String get importResultClose => 'Fermer';

  @override
  String importStravaFailed(Object error) {
    return 'Échec de l\'import : $error';
  }

  @override
  String get importTitle => 'Importer des courses';

  @override
  String get importStravaCardTitle => 'Strava';

  @override
  String get importStravaCardSubtitle =>
      'Importez toutes vos courses depuis un ZIP d\'export de données Strava';

  @override
  String get importStravaHowToHeader => 'Comment obtenir votre export Strava :';

  @override
  String get importStravaHowToSteps =>
      '1. Connectez-vous à strava.com dans un navigateur et ouvrez Réglages → Mon compte\n2. Sous « Télécharger ou supprimer votre compte », choisissez « Commencer »\n3. Choisissez « Demander votre archive »\n4. Strava vous envoie un lien par e-mail, en général en quelques heures\n5. Téléchargez le .zip sur ce téléphone et touchez le bouton ci-dessous. Toutes les tailles conviennent, inutile de le décompresser';

  @override
  String get importStravaButton => 'Importer un ZIP Strava';

  @override
  String importHealthButton(Object label) {
    return 'Importer depuis $label';
  }

  @override
  String get healthPlatformNameIos => 'Apple Santé';

  @override
  String get healthPlatformNameAndroid => 'Santé Connect';

  @override
  String get importCsvCardTitle => 'CSV';

  @override
  String get importCsvCardSubtitle =>
      'Réimportez un CSV exporté depuis les Réglages — courses uniquement, sans GPS';

  @override
  String get importCsvCardDescription =>
      'Chaque ligne du CSV devient une course manuelle (date, distance, durée, source). La trace GPS n\'est pas dans le CSV : les courses importées n\'auront donc pas de trace sur la carte.';

  @override
  String get importCsvButton => 'Importer un CSV';

  @override
  String get importBackupCardTitle => 'ZIP de sauvegarde complète';

  @override
  String get importBackupCardSubtitle =>
      'Restaurez courses, itinéraires et traces GPS depuis un fichier de sauvegarde';

  @override
  String get importBackupCardDescription =>
      'Aller-retour sans perte. Fonctionne sans connexion — les courses restaurées se synchronisent avec votre compte la prochaine fois que vous vous connectez.';

  @override
  String get importBackupMakeOne => 'Créer une sauvegarde';

  @override
  String get importBackupButton => 'Restaurer un ZIP de sauvegarde';

  @override
  String get importErrorsHeader => 'Erreurs';

  @override
  String importErrorsMore(Object count) {
    return '… et $count de plus';
  }

  @override
  String get importRestoreWarnOffline =>
      'Restauré hors ligne : les courses sont enregistrées sur cet appareil et seront synchronisées dès que vous vous connecterez. Le profil et les réglages ont été ignorés.';

  @override
  String get importRestoreWarnArchiveIncomplete =>
      'Cette sauvegarde indique qu\'elle était incomplète lors de sa création. Rien n\'a été écrasé : restaurez une sauvegarde complète pour combler les manques.';

  @override
  String importRestoreWarnProfile(String error) {
    return 'Le profil et les réglages n\'ont pas été restaurés : $error';
  }

  @override
  String importRestoreWarnRunNoId(int index) {
    return 'La course n° $index de la sauvegarde n\'a pas d\'identifiant et a été ignorée.';
  }

  @override
  String importRestoreWarnRouteNoId(int index) {
    return 'L\'itinéraire n° $index de la sauvegarde n\'a pas d\'identifiant et a été ignoré.';
  }

  @override
  String importRestoreWarnRunUnusableId(int index) {
    return 'La course n° $index de la sauvegarde a un identifiant que cette application ne peut pas utiliser et a été ignorée.';
  }

  @override
  String importRestoreWarnRouteUnusableId(int index) {
    return 'L\'itinéraire n° $index de la sauvegarde a un identifiant que cette application ne peut pas utiliser et a été ignoré.';
  }

  @override
  String importRestoreWarnRunPresent(String id) {
    return 'La course $id est déjà sur cet appareil et a été ignorée.';
  }

  @override
  String importRestoreWarnTrack(String id, String error) {
    return 'La trace GPS de la course $id n\'a pas été restaurée : $error';
  }

  @override
  String importRestoreWarnHeartRate(String id, String error) {
    return 'Les données de fréquence cardiaque de la course $id n\'ont pas été restaurées : $error';
  }

  @override
  String get importRestoreWarnHealthNoConsent =>
      'Les données de santé de cette sauvegarde, comme la fréquence cardiaque, n\'ont pas été restaurées : Threkir ne les conserve qu\'avec votre consentement. Donnez-le, puis restaurez à nouveau le même fichier.';

  @override
  String get importRestoreWarnHealthUnchecked =>
      'Les données de santé de cette sauvegarde, comme la fréquence cardiaque, n\'ont pas été restaurées : nous n\'avons pas pu vérifier votre consentement à leur conservation. Restaurez à nouveau le même fichier pour les récupérer.';

  @override
  String importRestoreWarnRun(String id, String error) {
    return 'La course $id n\'a pas été restaurée : $error';
  }

  @override
  String importRestoreWarnRoute(String id, String error) {
    return 'L\'itinéraire $id n\'a pas été restauré : $error';
  }

  @override
  String importRestoreWarnGymUnusableId(int index) {
    return 'La séance de musculation n° $index de la sauvegarde n\'a pas d\'identifiant utilisable par cette application et a été ignorée.';
  }

  @override
  String importRestoreWarnFoodUnusableId(int index) {
    return 'L\'entrée alimentaire n° $index de la sauvegarde n\'a pas d\'identifiant utilisable par cette application et a été ignorée.';
  }

  @override
  String importRestoreWarnGym(String error) {
    return 'Les séances de musculation n\'ont pas été restaurées : $error';
  }

  @override
  String importRestoreWarnFood(String error) {
    return 'Le journal alimentaire n\'a pas été restauré : $error';
  }

  @override
  String importRestoreWarnColumnsDropped(String names) {
    return 'Champs ignorés, inutilisés par cette version de l\'application : $names';
  }

  @override
  String get importRestoreWarnRunsSkipped =>
      'Les courses n\'ont pas été restaurées : le stockage des courses de cet appareil n\'est pas disponible.';

  @override
  String importFailuresHeading(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count activités n\'ont pas été importées',
      one: '$count activité n\'a pas été importée',
    );
    return '$_temp0';
  }

  @override
  String get importFailuresIntro =>
      'Relancez l\'import pour réessayer : ce qui est déjà importé est ignoré, rien n\'est dupliqué.';

  @override
  String importFailuresTruncated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count échecs supplémentaires n\'ont pas été enregistrés.',
      one: '$count échec supplémentaire n\'a pas été enregistré.',
    );
    return '$_temp0';
  }

  @override
  String get importFailuresShowDetail => 'Afficher chaque activité';

  @override
  String get importFailuresShare => 'Partager le rapport (CSV)';

  @override
  String get importFailuresShareFailed => 'Impossible de partager le rapport.';

  @override
  String get importFailuresDismiss => 'Masquer';

  @override
  String get importFailuresNoDate => 'Date inconnue';

  @override
  String get importFailuresReasonNetwork => 'Connexion interrompue';

  @override
  String get importFailuresReasonAuth => 'Déconnecté';

  @override
  String get importFailuresReasonRateLimited => 'Trop de requêtes';

  @override
  String get importFailuresReasonTooLarge => 'Fichier trop volumineux';

  @override
  String get importFailuresReasonUnparseable => 'Fichier illisible';

  @override
  String get importFailuresReasonRejected => 'Refusé par le serveur';

  @override
  String get importFailuresReasonUnknown => 'Erreur inconnue';

  @override
  String importStatusCloudPushDeferred(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses sont enregistrées sur cet appareil : leur envoi vers le cloud n\'a pas abouti. Il sera retenté à la prochaine synchronisation.',
      one:
          '$count course est enregistrée sur cet appareil : son envoi vers le cloud n\'a pas abouti. Il sera retenté à la prochaine synchronisation.',
    );
    return '$_temp0';
  }

  @override
  String importHeartRateNotKept(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count activités ont été importées sans leur fréquence cardiaque',
      one: '$count activité a été importée sans sa fréquence cardiaque',
    );
    return '$_temp0 : Threkir ne conserve la fréquence cardiaque qu\'avec votre consentement aux données de santé.';
  }

  @override
  String get importHealthSubtitleIos =>
      'Récupérez les séances enregistrées sur Apple Watch, Nike Run Club, Strava et d\'autres apps qui écrivent dans Apple Santé';

  @override
  String get importHealthSubtitleAndroid =>
      'Récupérez les séances que Samsung Health, Garmin, Fitbit et d\'autres apps enregistrent dans Santé Connect';

  @override
  String get importHealthDescriptionIos =>
      'Lit les résumés de séances (date, distance, durée, type) de la dernière année. Apple Santé n\'expose pas les traces GPS enregistrées par les apps tierces — les courses importées ainsi n\'auront pas de trace sur la carte.';

  @override
  String get importHealthDescriptionAndroid =>
      'Lit les résumés de séances (date, distance, durée, type) de la dernière année. La carte GPS d\'une séance est aussi importée quand Santé Connect autorise Threkir à la lire ; si certaines sont retenues, vous pouvez autoriser l\'accès aux cartes après l\'import.';

  @override
  String importHealthRoutesWithheld(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count activités importées ont des cartes GPS que Threkir n\'est pas autorisé à lire.',
      one:
          '$count activité importée a une carte GPS que Threkir n\'est pas autorisé à lire.',
    );
    return '$_temp0 Santé Connect protège l\'itinéraire d\'une séance par une autorisation distincte.';
  }

  @override
  String get importHealthRoutesAllowButton => 'Autoriser l\'import des cartes';

  @override
  String get importHealthRoutesRequesting =>
      'Demande d\'accès aux cartes à Santé Connect…';

  @override
  String get importHealthRoutesDenied =>
      'Accès aux cartes non accordé. Les imports resteront sans carte — vous pouvez le changer dans Santé Connect à tout moment.';

  @override
  String get importHealthRoutesAdding =>
      'Ajout des cartes aux activités importées…';

  @override
  String importHealthRoutesAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Cartes ajoutées à $count activités.',
      one: 'Carte ajoutée à $count activité.',
      zero: 'Aucune carte n\'a pu être ajoutée.',
    );
    return '$_temp0';
  }

  @override
  String importHealthCopiesAddedOnce(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses étaient en double dans $label et ont été ajoutées une seule fois.',
      one:
          '$count course était en double dans $label et a été ajoutée une seule fois.',
    );
    return '$_temp0';
  }

  @override
  String peopleFollowFailedBanner(Object error) {
    return 'Impossible de mettre à jour l\'abonnement : $error';
  }

  @override
  String get peopleSearchHint => 'Rechercher des coureurs par nom';

  @override
  String get peopleClearSearchTooltip => 'Effacer la recherche';

  @override
  String get commonClearSearch => 'Effacer la recherche';

  @override
  String get commonCancel => 'Annuler';

  @override
  String get commonOn => 'Activé';

  @override
  String get commonOff => 'Désactivé';

  @override
  String get placeSearchNoResults => 'Aucun lieu trouvé';

  @override
  String get placeSearchUnavailable =>
      'La recherche de lieux est indisponible pour le moment';

  @override
  String get placeSearchRetry => 'Réessayer';

  @override
  String get commonDismiss => 'Fermer';

  @override
  String commonTextTooLong(int count, int max) {
    return 'Trop long : $count/$max. Raccourcissez le texte pour continuer.';
  }

  @override
  String commonLabelValue(String label, String value) {
    return '$label : $value';
  }

  @override
  String commonSentencePair(String first, String second) {
    return '$first. $second';
  }

  @override
  String commonDateRange(String start, String end) {
    return '$start – $end';
  }

  @override
  String get settingsDevicesRemoveOverride => 'Supprimer le réglage';

  @override
  String get peopleSearchResultsHeader => 'Résultats de recherche';

  @override
  String get peopleSuggestedHeader => 'Suggérés pour vous';

  @override
  String peopleEmptySearchTitle(Object query) {
    return 'Aucun coureur ne correspond à « $query »';
  }

  @override
  String get peopleEmptySearchBody =>
      'Essayez un nom plus court ou différent. Les noms affichés sont publics ; les personnes qui n\'en ont pas encore défini n\'apparaîtront pas ici.';

  @override
  String get peopleEmptySuggestionsTitle => 'Aucune suggestion pour l\'instant';

  @override
  String get peopleEmptySuggestionsBody =>
      'Les suggestions proviennent des membres des clubs que vous avez rejoints. Rejoignez un club pour commencer à en voir ici.';

  @override
  String peoplePublicRunCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses publiques',
      one: '$count course publique',
    );
    return '$_temp0';
  }

  @override
  String peopleSharedClubsCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count clubs en commun',
      one: '$count club en commun',
    );
    return '$_temp0';
  }

  @override
  String get peopleNearbyHeader => 'Coureurs à proximité';

  @override
  String get peopleNearbySubtitle =>
      'Coureurs inscrits près de la zone que vous avez définie. Distance approximative uniquement, jamais une position en direct.';

  @override
  String get peopleNearbyEmptyTitle => 'Personne à proximité pour l\'instant';

  @override
  String get peopleNearbyEmptyBody =>
      'Activez « M\'afficher dans Coureurs à proximité » et définissez votre zone. Seuls les coureurs ayant fait de même peuvent vous trouver.';

  @override
  String get peopleNearbyEmptyAction =>
      'Ouvrir les réglages de confidentialité';

  @override
  String get peopleNearbyLoadFailed =>
      'Impossible de charger les coureurs à proximité.';

  @override
  String peopleNearbyWithin(String distance) {
    return 'À moins de $distance';
  }

  @override
  String peopleNearbyBeyond(String distance) {
    return 'À plus de $distance';
  }

  @override
  String get prefsDiscoverableNearby => 'M\'afficher dans Coureurs à proximité';

  @override
  String get prefsDiscoverableNearbySubtitle =>
      'Désactivé par défaut. Une fois activé, les autres coureurs qui se sont aussi inscrits voient que vous êtes approximativement à proximité : une distance approximative par rapport à la zone que vous avez définie, jamais votre position.';

  @override
  String get nearbyAreaTitle => 'Votre zone';

  @override
  String get nearbyAreaExplainer =>
      'Choisissez la ville ou le quartier où vous courez. Elle est enregistrée arrondie à environ un kilomètre et n\'est jamais votre position en direct. Les autres coureurs ne voient qu\'une distance approximative, jamais la zone elle-même.';

  @override
  String get nearbyAreaNone => 'Aucune zone définie';

  @override
  String nearbyAreaCurrent(String label) {
    return 'Zone actuelle : $label';
  }

  @override
  String get nearbyAreaSearchHint => 'Rechercher une ville ou un quartier';

  @override
  String get nearbyAreaSearchUnavailable =>
      'La recherche de lieux est indisponible pour le moment.';

  @override
  String get nearbyAreaNoResults =>
      'Aucun lieu ne correspond à cette recherche.';

  @override
  String get nearbyAreaSaved => 'Zone enregistrée';

  @override
  String get nearbyAreaSaveFailed => 'Impossible d\'enregistrer votre zone.';

  @override
  String get nearbyAreaLoadFailed => 'Impossible de charger votre zone.';

  @override
  String get nearbyAreaForget => 'Oublier ma zone';

  @override
  String get nearbyAreaForgetConfirmTitle => 'Oublier votre zone ?';

  @override
  String get nearbyAreaForgetConfirmBody =>
      'Vous n\'apparaîtrez plus aux coureurs à proximité jusqu\'à ce que vous définissiez à nouveau une zone.';

  @override
  String get nearbyAreaForgotten => 'Zone oubliée';

  @override
  String get nearbyAreaForgetFailed => 'Impossible d\'oublier votre zone.';

  @override
  String get peopleFallbackDisplayName => 'Coureur';

  @override
  String get peopleFollowingButton => 'Abonné';

  @override
  String get peopleFollowButton => 'Suivre';

  @override
  String get peopleSignedOutMessage =>
      'Connectez-vous pour rechercher et suivre d\'autres coureurs.';

  @override
  String get peopleSuggestionsLoadFailed =>
      'Impossible de charger les suggestions.';

  @override
  String get readinessCardHeader => 'État de forme';

  @override
  String get readinessBandHigh => 'élevé';

  @override
  String get readinessBandModerate => 'modéré';

  @override
  String get readinessBandLow => 'faible';

  @override
  String get readinessContributorForm => 'Équilibre d\'entraînement';

  @override
  String get readinessContributorSleep => 'Sommeil';

  @override
  String get readinessContributorRestingHr => 'Fréquence cardiaque au repos';

  @override
  String readinessAdviceLine(String reason, String next) {
    return '$reason. $next';
  }

  @override
  String get readinessAdviceNoSignal =>
      'Connectez vos données de sommeil et de fréquence cardiaque pour une vraie mesure de votre état de forme.';

  @override
  String get readinessAdviceNoSignalHigh =>
      'On dirait une bonne journée pour accélérer.';

  @override
  String get readinessNextLow =>
      'Envisagez une journée facile ou un jour de repos.';

  @override
  String get readinessNextModerate =>
      'Un effort régulier ou modéré convient aujourd\'hui.';

  @override
  String get readinessNextHigh =>
      'Vous êtes prêt pour un effort plus intense si c\'est prévu.';

  @override
  String get readinessReasonHeavyFatigue =>
      'Grosse fatigue — la charge d\'entraînement récente dépasse nettement votre forme';

  @override
  String get readinessReasonFatigued => 'Fatigué par l\'entraînement récent';

  @override
  String get readinessReasonSlightFatigue => 'Légère fatigue';

  @override
  String get readinessReasonFormNeutral => 'Fraîcheur neutre';

  @override
  String get readinessReasonFresh => 'Frais et bien récupéré';

  @override
  String get readinessReasonVeryFresh => 'Très frais — presque affûté';

  @override
  String get readinessReasonOverTapered =>
      'Trop affûté — vous risquez de perdre du mordant';

  @override
  String get readinessReasonVeryLittleSleep =>
      'Très peu de sommeil — la récupération en pâtit';

  @override
  String get readinessReasonShortSleep => 'Manque de sommeil';

  @override
  String get readinessReasonUnderSleep =>
      'Un peu en dessous de votre objectif de sommeil';

  @override
  String get readinessReasonWellRested => 'Bien reposé';

  @override
  String get readinessReasonExtendedSleep =>
      'Sommeil prolongé — la récupération devrait être solide';

  @override
  String readinessReasonHrWellAbove(int bpm) {
    return 'FC au repos $bpm bpm au-dessus de la normale — signe fort de maladie ou de récupération insuffisante';
  }

  @override
  String readinessReasonHrAbove(int bpm) {
    return 'FC au repos $bpm bpm au-dessus de la normale';
  }

  @override
  String get readinessReasonHrSlightlyHigh => 'FC au repos légèrement élevée';

  @override
  String get readinessReasonHrBaseline => 'FC au repos à la normale';

  @override
  String get readinessReasonHrBelow =>
      'FC au repos sous la normale — bien récupéré';

  @override
  String get todayTitle => 'Aujourd\'hui';

  @override
  String get progressTitle => 'Progression';

  @override
  String get progressSummaryTitle => 'Votre progression';

  @override
  String get progressSummaryOpenHint => 'Ouvrir votre progression';

  @override
  String get progressSummaryWeek => 'Cette semaine';

  @override
  String get progressSummaryMonth => 'Ce mois-ci';

  @override
  String get todayGoalsMore => 'Autres objectifs dans Progression';

  @override
  String get dashboardTrendGroupVolume => 'Volume';

  @override
  String get dashboardTrendGroupVolumeHint =>
      'Ce que vous avez couru, semaine après semaine';

  @override
  String get dashboardTrendGroupFitness => 'Condition et forme';

  @override
  String get dashboardTrendGroupFitnessHint =>
      'Forme du jour, condition physique et charge d\'entraînement';

  @override
  String get dashboardTrendGroupPerformance => 'Performances';

  @override
  String get dashboardTrendGroupPerformanceHint =>
      'Records personnels et temps prévus en compétition';

  @override
  String get dashboardTrendGroupEffort => 'Effort';

  @override
  String get dashboardTrendGroupEffortHint =>
      'L\'intensité de votre entraînement';

  @override
  String get dashboardTrendGroupRecent => 'Récent';

  @override
  String get dashboardTrendGroupRecentHint => 'Vos dernières séances';

  @override
  String get dashboardHeroNothingPlanned => 'Rien de prévu aujourd\'hui';

  @override
  String get dashboardHeroRestDay => 'Jour de repos';

  @override
  String get dashboardHeroRestDayBody => 'Rien au programme aujourd\'hui.';

  @override
  String get dashboardHeroRestDayGrisnir =>
      'De retour au matin, comme les boucs de Thor.';

  @override
  String get mascotMilestoneFirstRun =>
      'Première course enregistrée. C\'était la plus dure.';

  @override
  String get mascotMilestoneFirst5k => 'Votre premier 5 km. Ça compte.';

  @override
  String get mascotMilestoneBadge => 'Badge obtenu. Ça vaut un bond.';

  @override
  String get mascotMilestoneBest => 'Nouveau record. Ça vaut un bond.';

  @override
  String get mascotMilestoneLongest => 'Votre plus longue course à ce jour.';

  @override
  String get mascotOnboardingLine => 'Grisnir attend au départ du sentier.';

  @override
  String dashboardHeroReadiness(int score) {
    return 'État de forme $score';
  }

  @override
  String get progressHideGroup => 'Masquer de la page Progression';

  @override
  String dashboardCardHidden(String name) {
    return 'Groupe « $name » masqué de la page Progression.';
  }

  @override
  String get dashboardCardHiddenAction => 'Gérer les cartes';

  @override
  String get dashboardHideCardFailed =>
      'Impossible de masquer cette carte. Réessayez.';

  @override
  String get readinessFromLoadOnly =>
      'Calculé uniquement à partir de votre charge d\'entraînement. Le sommeil et la fréquence cardiaque au repos ne sont pas encore pris en compte.';

  @override
  String get intensityZone1 => 'Z1 (récupération)';

  @override
  String get intensityZone2 => 'Z2 (facile)';

  @override
  String get intensityZone3 => 'Z3 (tempo)';

  @override
  String get intensityZone4 => 'Z4 (seuil)';

  @override
  String get intensityZone5 => 'Z5 (max)';

  @override
  String get missingMapTilesTitle =>
      'Utilisation des tuiles de secours OpenStreetMap';

  @override
  String get prefsLanguage => 'Langue';

  @override
  String get prefsLanguageSystem => 'Paramètre système';

  @override
  String get localeNameEn => 'English';

  @override
  String get localeNameDe => 'Deutsch';

  @override
  String get localeNameFr => 'Français';

  @override
  String get localeNameEs => 'Español';

  @override
  String get localeNameJa => '日本語';

  @override
  String get localeNamePtBR => 'Português (Brasil)';

  @override
  String get navHome => 'Accueil';

  @override
  String get navRun => 'Courir';

  @override
  String get navHistory => 'Historique';

  @override
  String get navSocial => 'Social';

  @override
  String get navSettings => 'Réglages';

  @override
  String get navStartRun => 'Courir';

  @override
  String get navStartWalk => 'Marcher';

  @override
  String get navStartRide => 'Rouler';

  @override
  String get navStartTrailRun => 'Trail';

  @override
  String get navStartStroller => 'Poussette';

  @override
  String get startRecordingRun => 'Démarrer une course';

  @override
  String get startRecordingWalk => 'Démarrer une marche';

  @override
  String get startRecordingRide => 'Démarrer une sortie vélo';

  @override
  String get startRecordingTrailRun => 'Démarrer un trail';

  @override
  String get startRecordingStroller => 'Démarrer une course avec poussette';

  @override
  String get logModalityShownGym => 'La muscu est maintenant affichée';

  @override
  String get navRecording => 'En cours';

  @override
  String get navStop => 'Arrêter';

  @override
  String get navStart => 'Démarrer';

  @override
  String get navStarting => 'Démarrage';

  @override
  String get runStartingA11yLabel => 'Démarrage de la course';

  @override
  String navOpenRecorderA11yLabel(String activity) {
    return 'Ouvrir l\'écran d\'enregistrement ($activity)';
  }

  @override
  String get runCancelStartA11yLabel => 'Annuler le départ';

  @override
  String get logReturnToRunA11yLabel => 'Revenir à votre course';

  @override
  String get navFitness => 'Fitness';

  @override
  String get navTraining => 'Entraînement';

  @override
  String get navYou => 'Vous';

  @override
  String get fitnessTabRuns => 'Courses';

  @override
  String get fitnessTabGym => 'Muscu';

  @override
  String get fitnessTabNutrition => 'Nutrition';

  @override
  String get fitnessRunsRoutes => 'Itinéraires';

  @override
  String get fitnessRunsPlans => 'Plans d\'entraînement';

  @override
  String get runSurfaceTabPlans => 'Plans';

  @override
  String get runSurfaceTabRacesCourses => 'Épreuves et parcours';

  @override
  String get gymSurfaceLabel => 'Sections muscu';

  @override
  String get gymTabLog => 'Journal';

  @override
  String get gymTabRecords => 'Records';

  @override
  String get gymPeerRoutines => 'Routines de gym';

  @override
  String get gymPeerSessions => 'Plans de séance';

  @override
  String get homeAskCoach => 'Demander au coach';

  @override
  String get homeAskCoachSubtitle =>
      'Des conseils sur vos courses, votre muscu et votre nutrition';

  @override
  String get homeAskCoachSubtitleRunOnly =>
      'Des conseils sur vos courses, votre entraînement et votre récupération';

  @override
  String get homeCoachTitle => 'Coach';

  @override
  String get homeCoachSubtitleTools => 'Courses guidées, athlètes et coachs';

  @override
  String get youProfileTitle => 'Votre profil';

  @override
  String get homeTrainingPlanLabel => 'Plan d\'entraînement';

  @override
  String homeRaceInDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Épreuve dans $days jours',
      one: 'Épreuve demain',
    );
    return '$_temp0';
  }

  @override
  String get homeRaceDay => 'Jour J';

  @override
  String homePlanUpNext(String name, String date) {
    return 'À suivre : $name, commence le $date';
  }

  @override
  String homePlanStartsInDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Commence dans $days jours',
      one: 'Commence demain',
    );
    return '$_temp0';
  }

  @override
  String get youViewProfile => 'Voir le profil';

  @override
  String get youEditProfile => 'Modifier le profil';

  @override
  String get editProfileSubtitle => 'Photo, nom et nom d\'utilisateur';

  @override
  String get editProfileUsername => 'Nom d\'utilisateur';

  @override
  String get editProfileUsernameHelp =>
      'Votre @nom d\'utilisateur public — 3 à 30 lettres minuscules, chiffres ou traits de soulignement. Les autres peuvent vous trouver ainsi.';

  @override
  String get editProfileUsernameTaken => 'Ce nom d\'utilisateur est déjà pris.';

  @override
  String get editProfileUsernameInvalid =>
      'Utilisez 3 à 30 lettres minuscules, chiffres ou traits de soulignement.';

  @override
  String get editProfileSaving => 'Enregistrement…';

  @override
  String get editProfileSaved => 'Profil enregistré';

  @override
  String get editProfileSaveFailed =>
      'Impossible d\'enregistrer votre profil. Veuillez réessayer.';

  @override
  String get prefsSectionModalities => 'Muscu et nutrition';

  @override
  String get prefsShowGym => 'Afficher la muscu';

  @override
  String get prefsShowGymSubtitle =>
      'Ajoute l\'onglet Muscu, « Enregistrer une séance » et vos séances sur l\'accueil';

  @override
  String get prefsShowNutrition => 'Afficher la nutrition';

  @override
  String get prefsShowNutritionSubtitle =>
      'Ajoute l\'onglet Nutrition, « Enregistrer un aliment » et les repas du jour sur l\'accueil';

  @override
  String get bodyMetricsTitle => 'Données corporelles';

  @override
  String get bodyMetricsTileSubtitle =>
      'Taille, poids et objectifs nutritionnels';

  @override
  String get bodyMetricsConsentTitle => 'Stocker les données de santé';

  @override
  String get bodyMetricsConsentSubtitle =>
      'Threkir conserve votre genre, votre taille, votre historique de poids, toute information sur le cycle ou la grossesse, la fréquence cardiaque enregistrée avec vos activités, les cibles de fréquence cardiaque de vos plans, votre réglage relatif aux médicaments qui modifient votre fréquence cardiaque, votre journal alimentaire et vos scores de bilan avant les séances, et les utilise avec votre date de naissance en tant que données de santé (art. 9, par. 2, point a, du RGPD) pour personnaliser votre entraînement et vos objectifs nutritionnels et vous placer dans les classements de segments par genre et par tranche d\'âge, uniquement tant que cette option est activée. Désactivez-la puis enregistrez pour retirer votre consentement et effacer ces données ; votre date de naissance reste enregistrée pour indiquer votre âge.';

  @override
  String get bodyMetricsHeight => 'Taille';

  @override
  String get bodyMetricsWeight => 'Poids';

  @override
  String get bodyMetricsActivityLevel => 'Niveau d\'activité';

  @override
  String get bodyMetricsGoal => 'Objectif';

  @override
  String get bodyMetricsTargetsHint =>
      'Sert à estimer vos objectifs quotidiens de calories et de macros.';

  @override
  String get bodyMetricsSaveHint =>
      'Cette section n\'est enregistrée que lorsque vous touchez « Enregistrer ».';

  @override
  String get bodyMetricsUnsaved => 'Modifications non enregistrées';

  @override
  String get bodyMetricsNutritionHeading => 'Objectifs nutritionnels';

  @override
  String get bodyMetricsAutosaveHint =>
      'Les modifications ici sont enregistrées automatiquement.';

  @override
  String get bodyMetricsLeaveMessage =>
      'Vous avez modifié vos mesures corporelles sans les enregistrer. Quitter sans enregistrer ?';

  @override
  String get bodyMetricsConsentRequired =>
      'Activez le stockage des données de santé pour enregistrer la taille et le poids.';

  @override
  String get bodyMetricsWithdrawTitle =>
      'Retirer le consentement aux données de santé ?';

  @override
  String get bodyMetricsWithdrawBody =>
      'Cela efface définitivement votre genre, votre taille, votre historique de poids, toute information sur le cycle ou la grossesse, la fréquence cardiaque enregistrée avec vos activités, les cibles de fréquence cardiaque de vos plans, votre réglage relatif aux médicaments qui modifient votre fréquence cardiaque, votre journal alimentaire et vos scores de bilan avant les séances. Vos activités elles-mêmes sont conservées, et votre date de naissance reste enregistrée pour indiquer votre âge, mais n\'est plus utilisée en tant que donnée de santé. Cette action est irréversible.';

  @override
  String get bodyMetricsWithdrawConfirm => 'Retirer et effacer';

  @override
  String get healthConsentFoodTitle =>
      'Votre journal alimentaire est une donnée de santé';

  @override
  String get healthConsentFoodBody =>
      'Threkir ne conserve un journal alimentaire qu\'avec votre consentement aux données de santé. Rien n\'est enregistré tant que vous ne l\'avez pas donné.';

  @override
  String get healthConsentGiveAction => 'Consulter le consentement';

  @override
  String get bodyMetricsSaved => 'Enregistré';

  @override
  String bodyMetricsSaveFailed(String error) {
    return 'Échec de l\'enregistrement : $error';
  }

  @override
  String bodyMetricsPrefSaveFailed(String error) {
    return 'Impossible d\'enregistrer : $error';
  }

  @override
  String get bodyMetricsLoadError =>
      'Impossible de charger les données corporelles.';

  @override
  String get safetyTitle => 'Contacts de sécurité';

  @override
  String get safetyTileSubtitle =>
      'Envoyez un e-mail à une personne de confiance à la fin d\'une course';

  @override
  String get safetyIntro =>
      'Un contact de sécurité reçoit un e-mail lorsque vous terminez une course — même privée — pour qu\'une personne de confiance sache que vous êtes bien rentré.';

  @override
  String get safetyAddLabel => 'E-mail du contact';

  @override
  String get safetyAddHint => 'partenaire@example.com';

  @override
  String get safetyPhoneLabel => 'Téléphone pour SMS (facultatif)';

  @override
  String get safetyPhoneHint =>
      'Ajoutez un numéro de mobile et ce contact pourra aussi être alerté par SMS — il choisit lors de la confirmation. Les alertes par e-mail sont toujours envoyées.';

  @override
  String get safetyInvalidPhone =>
      'Saisissez le numéro au format international, par ex. +447700900123.';

  @override
  String get safetySmsBadge => 'SMS activé';

  @override
  String get safetySmsPending =>
      'SMS désactivé — le contact n\'a pas encore accepté';

  @override
  String get safetyConfirmSmsLabel => 'M\'alerter aussi par SMS';

  @override
  String get safetyContactOfTitle => 'Vous êtes contact de sécurité';

  @override
  String get safetyContactOfIntro =>
      'Ces personnes vous ont désigné comme contact d\'urgence et vous avez confirmé. Vous pouvez changer la façon dont vous êtes alerté, ou vous retirer, à tout moment.';

  @override
  String safetyContactOfFor(String name) {
    return 'Contact d\'urgence de $name';
  }

  @override
  String get safetyContactOfSmsLabel =>
      'M\'alerter par SMS en plus de l\'e-mail';

  @override
  String get safetyContactOfNoPhone =>
      'Les alertes par SMS nécessitent un numéro de mobile pour vous, et aucun n\'est enregistré. Les e-mails sont toujours envoyés.';

  @override
  String get safetyContactOfSmsOnToast => 'Alertes SMS activées.';

  @override
  String get safetyContactOfSmsOffToast => 'Alertes SMS désactivées.';

  @override
  String get safetyContactOfSmsNoChange =>
      'Cette relation n\'est plus active — la personne l\'a probablement supprimée.';

  @override
  String safetyContactOfSmsFailed(String error) {
    return 'Impossible de modifier votre choix SMS : $error';
  }

  @override
  String get safetyContactOfWithdraw => 'Me retirer';

  @override
  String get safetyContactOfWithdrawConfirm =>
      'Ne plus être le contact de sécurité de cette personne ? Elle ne pourra plus vous alerter et devrait vous envoyer une nouvelle demande.';

  @override
  String get safetyContactOfWithdrawnToast =>
      'Vous n\'êtes plus contact de sécurité.';

  @override
  String safetyContactOfWithdrawFailed(String error) {
    return 'Impossible de se retirer : $error';
  }

  @override
  String get safetyAddButton => 'Ajouter un contact';

  @override
  String get safetyAdding => 'Ajout…';

  @override
  String get safetyEmpty => 'Aucun contact de sécurité pour le moment.';

  @override
  String get safetyLoadFailed =>
      'Impossible de charger vos contacts de sécurité. Rien n\'a été supprimé. Vérifiez votre connexion et réessayez.';

  @override
  String get safetyStatusPending => 'En attente — confirmation requise';

  @override
  String get safetyStatusConfirmed => 'Confirmé';

  @override
  String get safetyRemove => 'Supprimer';

  @override
  String get safetyRemoveConfirm => 'Supprimer ce contact de sécurité ?';

  @override
  String safetyAddFailed(String error) {
    return 'Impossible d\'ajouter le contact : $error';
  }

  @override
  String safetyRemoveFailed(String error) {
    return 'Impossible de supprimer le contact : $error';
  }

  @override
  String safetySettingSaveFailed(String error) {
    return 'Impossible d\'enregistrer le réglage : $error';
  }

  @override
  String get prefsSettingSaveFailed => 'Impossible d\'enregistrer le réglage.';

  @override
  String get safetyInvalidEmail => 'Saisissez une adresse e-mail valide.';

  @override
  String get safetyAddedToast =>
      'Contact ajouté — nous lui avons envoyé un e-mail de confirmation.';

  @override
  String get safetyRemovedToast => 'Contact supprimé.';

  @override
  String get safetyIncomingTitle => 'Demandes pour vous';

  @override
  String get safetyIncomingIntro =>
      'Ces personnes vous ont demandé d\'être leur contact de sécurité. Confirmez pour recevoir un e-mail lorsqu\'elles terminent une course.';

  @override
  String safetyIncomingFrom(String name) {
    return 'De $name';
  }

  @override
  String get safetyConfirm => 'Confirmer';

  @override
  String get safetyDecline => 'Refuser';

  @override
  String get safetyConfirmedToast =>
      'Vous êtes maintenant contact de sécurité.';

  @override
  String get safetyDeclinedToast => 'Demande refusée.';

  @override
  String safetyConfirmFailed(String error) {
    return 'Impossible de confirmer la demande. Vous n\'êtes pas encore le contact de sécurité de cette personne. $error';
  }

  @override
  String safetyDeclineFailed(String error) {
    return 'Impossible de refuser la demande. Elle est toujours en attente. $error';
  }

  @override
  String get safetyConfirmGone =>
      'Rien n\'a été confirmé. Cette demande n\'est plus en attente. Elle a déjà reçu une réponse, ou la personne l\'a supprimée.';

  @override
  String get safetyRequestGone =>
      'Cette demande n\'est plus en attente. Elle a déjà reçu une réponse, ou la personne l\'a supprimée.';

  @override
  String safetyAnswerUnread(String error) {
    return 'Impossible de savoir si cela a été enregistré. Vérifiez à nouveau ici avant de vous y fier. $error';
  }

  @override
  String get safetyUnknownRunner => 'Un coureur Threkir';

  @override
  String get safetyOverdueTitle => 'Alerte de retard';

  @override
  String get safetyOverdueIntro =>
      'Si une course partagée en direct reste silencieuse plus longtemps que cette durée, vos contacts confirmés reçoivent un e-mail avec votre lien en direct.';

  @override
  String get safetyOverdueLabel => 'Alerter après un silence de';

  @override
  String get safetyOverdueOff => 'Désactivé';

  @override
  String safetyOverdueMinutesOption(int minutes) {
    return '$minutes min';
  }

  @override
  String get safetyOverdueNote =>
      'S\'applique à toute course avec partage en direct actif. Le silence peut aussi être une perte de signal — l\'e-mail le précise. Les contacts sont alertés une fois par course ; terminer la course envoie le message rassurant habituel.';

  @override
  String get safetyOverdueSaved => 'Alerte de retard mise à jour';

  @override
  String get safetyAutoLiveShareTitle => 'Partage en direct automatique';

  @override
  String get safetyAutoLiveShareSubtitle =>
      'Démarre automatiquement un partage en direct au début d\'une course sur ce téléphone. La course en cours est visible par toute personne ayant le lien ; à la fin de la course, elle retrouve votre visibilité par défaut.';

  @override
  String get safetyAutoLiveShareSafetySubtitle =>
      'Démarre automatiquement un partage en direct quand une course commence sur ce téléphone. Il n\'est jamais public : seuls vos contacts de sécurité confirmés peuvent le suivre, via le lien qu\'une alerte de retard ou de sortie d\'itinéraire leur envoie. Activé par défaut dès qu\'une alerte est configurée.';

  @override
  String get safetyOffRouteTitle => 'Alerte hors itinéraire';

  @override
  String get safetyOffRouteSubtitle =>
      'Prévenez un contact confirmé si vous quittez durablement votre itinéraire prévu lors d\'une course partagée en direct.';

  @override
  String get runOffRouteAlertSent =>
      'Nous avons prévenu votre contact de sécurité : vous êtes hors itinéraire depuis un moment.';

  @override
  String get runAutoLiveShareStarted =>
      'Partage en direct actif — envoyez le lien via « Partager le lien en direct »';

  @override
  String get runSafetyLiveShareStarted =>
      'Partage de sécurité actif — seuls vos contacts de sécurité peuvent suivre, et seulement après une alerte';

  @override
  String get runSafetyNudgeSolo =>
      'Vous courez seul(e) après la tombée de la nuit ? Partagez un lien en direct pour que quelqu\'un puisse vous suivre.';

  @override
  String get runSafetyNudgeShareAction => 'Partager';

  @override
  String get activitySedentary => 'Surtout assis (travail de bureau)';

  @override
  String get activityLight => 'Légèrement actif (peu de mouvement quotidien)';

  @override
  String get activityModerate => 'Modérément actif (souvent debout)';

  @override
  String get activityVeryActive => 'Journée très active (travail physique)';

  @override
  String get activityExtraActive =>
      'Extrêmement actif (travail physique intense)';

  @override
  String get goalLose => 'Perdre du poids';

  @override
  String get goalMaintain => 'Maintenir le poids';

  @override
  String get goalGain => 'Prendre du poids';

  @override
  String get homeTodaysLift => 'Séance du jour';

  @override
  String get settingsSectionAppsData => 'Apps et données';

  @override
  String get settingsSectionProfile => 'Profil';

  @override
  String get settingsSearchHint => 'Rechercher dans les réglages';

  @override
  String settingsSearchNoResults(String query) {
    return 'Aucun réglage ne correspond à « $query ».';
  }

  @override
  String get settingsSectionAccountLegal => 'Compte et mentions légales';

  @override
  String get authEmailLabel => 'E-mail';

  @override
  String get authPasswordLabel => 'Mot de passe';

  @override
  String get authShowPassword => 'Afficher le mot de passe';

  @override
  String get authHidePassword => 'Masquer le mot de passe';

  @override
  String get authOrDivider => 'OU';

  @override
  String get authErrorOffline =>
      'Vous semblez être hors ligne. Vérifiez votre connexion et réessayez.';

  @override
  String get authErrorInvalidCredentials =>
      'E-mail ou mot de passe incorrect. Veuillez réessayer.';

  @override
  String get authErrorRateLimited =>
      'Trop de tentatives. Veuillez patienter un instant et réessayer.';

  @override
  String get authErrorGeneric =>
      'Une erreur s\'est produite. Veuillez réessayer.';

  @override
  String get authErrorNotSignedIn =>
      'Vous devez être connecté pour faire cela. Connectez-vous et réessayez.';

  @override
  String get authErrorEmailExists =>
      'Un compte existe déjà avec cet e-mail. Connectez-vous plutôt.';

  @override
  String get authErrorEmailNotConfirmed =>
      'Confirmez d\'abord votre e-mail — recherchez le lien de confirmation dans votre boîte de réception.';

  @override
  String get authErrorLinkExpired =>
      'Ce lien a expiré ou a déjà été utilisé. Demandez-en un nouveau pour continuer.';

  @override
  String authErrorWeakPassword(int minLength) {
    return 'Ce mot de passe est trop faible. Utilisez au moins $minLength caractères.';
  }

  @override
  String get authErrorInvalidEmail => 'Saisissez une adresse e-mail valide.';

  @override
  String authErrorPasswordTooShort(int minLength) {
    return 'Le mot de passe doit comporter au moins $minLength caractères.';
  }

  @override
  String get signInTitle => 'Se connecter';

  @override
  String get signInHeadline =>
      'Synchronisez vos courses sur tous vos appareils';

  @override
  String get signInSubtitle =>
      'Connectez-vous pour sauvegarder vos courses et les consulter dans l\'app web.';

  @override
  String get signInButton => 'Se connecter';

  @override
  String get signInForgotPassword => 'Mot de passe oublié ?';

  @override
  String get signInResetNeedEmail =>
      'Saisissez d\'abord votre e-mail ci-dessus, puis touchez Mot de passe oublié.';

  @override
  String get signInResetSent =>
      'Si cet e-mail est enregistré, nous avons envoyé un lien de réinitialisation.';

  @override
  String get signInResendConfirmation => 'Renvoyer l\'e-mail de confirmation';

  @override
  String get signInConfirmationResent =>
      'Si cette adresse est enregistrée, nous avons envoyé un nouveau lien de confirmation.';

  @override
  String get signInWithApple => 'Se connecter avec Apple';

  @override
  String get signInWithGoogle => 'Se connecter avec Google';

  @override
  String get googleSignInSoon =>
      'La connexion avec Google arrive bientôt. Pour l\'instant, utilisez l\'e-mail.';

  @override
  String get appleSignInSoon =>
      'La connexion avec Apple arrive bientôt. Pour l\'instant, utilisez l\'e-mail.';

  @override
  String get signInContinueOffline => 'Continuer hors ligne';

  @override
  String get signInCreateAccountPrompt => 'Pas encore de compte ? Créez-en un';

  @override
  String get signUpTitle => 'Créer un compte';

  @override
  String get signUpHeadline => 'Commencez à suivre vos courses';

  @override
  String get signUpSubtitle =>
      'Créez un compte pour sauvegarder vos courses et les consulter dans l\'app web.';

  @override
  String get signUpButton => 'Créer un compte';

  @override
  String get signUpConfirmAge => 'J\'ai 16 ans ou plus';

  @override
  String get signUpAcceptPrefix => 'J\'accepte les ';

  @override
  String get signUpAcceptConjunction => ' et la ';

  @override
  String get signUpErrorConfirmAge =>
      'Veuillez confirmer que vous avez 16 ans ou plus pour continuer.';

  @override
  String get signUpErrorAcceptTerms =>
      'Veuillez accepter les Conditions d\'utilisation et la Politique de confidentialité pour continuer.';

  @override
  String get signUpConfirmPasswordLabel => 'Confirmer le mot de passe';

  @override
  String signUpErrorPasswordTooShort(int min) {
    return 'Le mot de passe doit contenir au moins $min caractères.';
  }

  @override
  String get signUpErrorPasswordMismatch =>
      'Les mots de passe ne correspondent pas.';

  @override
  String get signUpCheckEmailTitle => 'Vérifiez votre boîte mail';

  @override
  String signUpCheckEmailBody(String email) {
    return 'Nous avons envoyé un lien de confirmation à $email. Ouvrez-le pour finaliser la création de votre compte.';
  }

  @override
  String get signUpCheckEmailBack => 'Retour à la connexion';

  @override
  String get signUpContinueWithApple => 'Continuer avec Apple';

  @override
  String get signUpContinueWithGoogle => 'Continuer avec Google';

  @override
  String get signUpSignInPrompt => 'Vous avez déjà un compte ? Connectez-vous';

  @override
  String get onboardingTrackTitle => 'Suivez chaque course';

  @override
  String get onboardingTrackBody =>
      'Enregistrement GPS avec carte en direct, splits, allure, cadence et dénivelé. Fonctionne entièrement hors ligne — connectez-vous plus tard pour synchroniser sur tous vos appareils.';

  @override
  String get onboardingRoutesTitle => 'Suivez des itinéraires';

  @override
  String get onboardingRoutesBody =>
      'Importez des fichiers GPX ou KML, ou synchronisez des itinéraires depuis l\'app web. Recevez des alertes de déviation pendant votre course.';

  @override
  String get onboardingLocationTitle => 'Accès à la localisation';

  @override
  String get onboardingLocationBodyAndroid =>
      'Threkir relève votre position GPS pour enregistrer une course et continue de la demander écran éteint — une notification indique qu\'un enregistrement est en cours. Votre position reste sur cet appareil tant que vous ne synchronisez ni ne partagez une course. La demande suivante accorde l\'accès pendant l\'utilisation de l\'app, ce que la première demande d\'Android ne peut pas dépasser ; avec ce seul accès, Android peut cesser d\'envoyer votre position écran éteint ou lorsque vous êtes dans une autre app. Avant votre première course, Threkir propose le passage à « Toujours autoriser », qui fiabilise alors le suivi. Si vous refusez, les courses enregistrent toujours le temps et les pas — mais ni carte, ni distance, ni allure.';

  @override
  String get onboardingLocationBodyIos =>
      'Threkir relève votre position GPS pour enregistrer une course, y compris écran éteint ou lorsque vous êtes dans une autre app. Votre position reste sur cet appareil tant que vous ne synchronisez ni ne partagez une course. Vous pouvez le modifier à tout moment dans Réglages › Confidentialité et sécurité › Service de localisation › Threkir. Si vous refusez, les courses enregistrent toujours le temps et les pas — mais ni carte, ni distance, ni allure.';

  @override
  String get onboardingLocationDeniedTitle => 'Pas d\'accès à la position';

  @override
  String get onboardingLocationDeniedBody =>
      'Threkir peut toujours chronométrer vos courses et compter vos pas, mais sans la position il n\'y a ni carte, ni distance, ni allure. Vous pouvez l\'autoriser quand vous voulez.';

  @override
  String get onboardingLocationDeniedSettings => 'Ouvrir les réglages';

  @override
  String get onboardingLocationDeniedContinue => 'Continuer sans';

  @override
  String get onboardingPrivacyTitle => 'Qui voit vos courses ?';

  @override
  String get onboardingPrivacyBody =>
      'Choisissez un réglage par défaut pour les nouvelles courses. Vous pouvez le modifier à tout moment dans les Réglages et le remplacer pour n\'importe quelle course.';

  @override
  String get onboardingAccountTitle =>
      'Gardez vos courses au-delà de ce téléphone';

  @override
  String get onboardingAccountBody =>
      'Un compte synchronise vos courses avec l\'app web et vos autres appareils, et les récupère si vous perdez celui-ci. Vous pouvez courir sans : tout fonctionne hors ligne ici, et vous pourrez en créer un plus tard depuis Vous.';

  @override
  String get onboardingAccountCreate => 'Créer un compte gratuit';

  @override
  String get onboardingAccountSignIn => 'J\'ai déjà un compte';

  @override
  String get onboardingAccountLater => 'Pas maintenant';

  @override
  String get onboardingNext => 'Suivant';

  @override
  String get setupPageTitle => 'Configurez votre compte';

  @override
  String get setupSkip => 'Ignorer la configuration';

  @override
  String get setupSkipStep => 'Ignorer';

  @override
  String get setupLeaveTitle => 'Quitter la configuration ?';

  @override
  String get setupLeaveBody =>
      'Ce que vous avez saisi ici ne sera pas enregistré. Vous pourrez tout configurer plus tard depuis les Réglages.';

  @override
  String get setupLeaveStay => 'Continuer la configuration';

  @override
  String get setupLeaveConfirm => 'Quitter';

  @override
  String get setupBack => 'Retour';

  @override
  String get setupContinue => 'Continuer';

  @override
  String get setupSaving => 'Enregistrement…';

  @override
  String get setupOpenDashboard => 'Ouvrir le tableau de bord';

  @override
  String get setupCreatePlanCta => 'Créer mon plan d\'entraînement';

  @override
  String get setupWelcomeToast => 'Bienvenue sur Threkir !';

  @override
  String setupSaveError(String message) {
    return 'Impossible d\'enregistrer votre configuration : $message';
  }

  @override
  String setupPrefsSaveError(String message) {
    return 'Votre compte est configuré, mais vos préférences n\'ont pas été enregistrées : $message';
  }

  @override
  String get setupOfflineHint =>
      'Impossible de joindre le serveur pour le moment. Vous pouvez terminer la configuration plus tard — tout est modifiable dans les Réglages.';

  @override
  String get setupFinishLater => 'Terminer plus tard';

  @override
  String get setupNameTitle => 'Comment doit-on vous appeler ?';

  @override
  String get setupNameHint =>
      'C\'est le nom que les autres coureurs voient sur votre profil et vos courses partagées.';

  @override
  String get setupNameLabel => 'Nom affiché';

  @override
  String get setupNamePlaceholder => 'ex. Alex Coureur';

  @override
  String get setupUnitsTitle => 'Kilomètres ou miles ?';

  @override
  String get setupUnitsHint =>
      'Nous l\'utiliserons partout où des distances et des allures sont affichées. Modifiable à tout moment dans les Réglages.';

  @override
  String get setupUnitKm => 'Kilomètres';

  @override
  String get setupUnitKmSample => '5,0 km · 5:00 /km';

  @override
  String get setupUnitMi => 'Miles';

  @override
  String get setupUnitMiSample => '3,1 mi · 8:03 /mi';

  @override
  String get setupGoalTitle => 'Quel est votre objectif principal ?';

  @override
  String get setupGoalHint =>
      'Nous l\'utiliserons pour suggérer un plan d\'entraînement adapté. Facultatif — vous pouvez l\'ignorer.';

  @override
  String get setupGoalGeneralFitness => 'Rester en forme + en bonne santé';

  @override
  String get setupGoalWeightLoss => 'Perdre du poids';

  @override
  String get setupGoal5k => 'Courir un 5 km';

  @override
  String get setupGoal10k => 'Courir un 10 km';

  @override
  String get setupGoalHalf => 'Courir un semi-marathon';

  @override
  String get setupGoalMarathon => 'Courir un marathon';

  @override
  String get setupAboutTitle => 'Un peu sur vous';

  @override
  String get setupAboutHint =>
      'Facultatif. Aide à personnaliser les estimations d\'allure et de calories. Vous choisissez de donner ou non votre consentement aux données de santé.';

  @override
  String get setupGenderLabel => 'Genre';

  @override
  String get setupGenderPreferNot => 'Préfère ne pas répondre';

  @override
  String get setupGenderFemale => 'Femme';

  @override
  String get setupGenderMale => 'Homme';

  @override
  String get setupDobLabel => 'Date de naissance';

  @override
  String get setupDobNote =>
      'Utilisée pour exclure les comptes des moins de 18 ans de la recherche par nom, et pour les résultats avec indice d\'âge si vous donnez votre consentement aux données de santé.';

  @override
  String get setupDobPlaceholder => 'Touchez pour choisir';

  @override
  String get setupWeightLabel => 'Poids';

  @override
  String setupWeightPlaceholder(String example) {
    return 'ex. $example';
  }

  @override
  String get setupHealthConsent =>
      'Je consens à ce que Threkir conserve mon genre, ma taille, mon historique de poids, toute information sur le cycle ou la grossesse, la fréquence cardiaque enregistrée avec mes activités, les cibles de fréquence cardiaque de mes plans, mon réglage relatif aux médicaments qui modifient ma fréquence cardiaque, mon journal alimentaire et mes scores de bilan avant les séances, et les utilise avec ma date de naissance en tant que données de santé (art. 9, par. 2, point a, du RGPD) pour personnaliser mon entraînement et mes objectifs nutritionnels et me placer dans les classements de segments par genre et par tranche d\'âge. Je peux retirer ce consentement à tout moment.';

  @override
  String get setupPrivacyTitle => 'Qui voit vos courses ?';

  @override
  String get setupPrivacyHint =>
      'Choisissez une valeur par défaut pour les nouvelles courses. Modifiable à tout moment et remplaçable course par course.';

  @override
  String get setupNotificationsTitle => 'Restez informé';

  @override
  String get setupNotificationsHint =>
      'Choisissez le nombre de notifications push souhaitées. Réglage affiné plus tard dans les Réglages.';

  @override
  String get setupTrackTitle => 'Que voulez-vous suivre ?';

  @override
  String get setupTrackHint =>
      'La course est toujours activée. Activez la muscu ou la nutrition pour ajouter son onglet et son action d\'enregistrement. Vous pourrez changer cela plus tard dans les Réglages.';

  @override
  String get setupTrackRunning => 'Course';

  @override
  String get setupTrackRunningAlwaysOn => 'Toujours activée';

  @override
  String get setupImportTitle => 'Importez votre historique de course';

  @override
  String get setupImportHint =>
      'Vous enregistrez déjà vos courses ailleurs ? Importez-les pour que votre tableau de bord, vos records personnels et vos badges soient remplis dès le départ. Chaque source ouvre son import, puis vous revenez ici.';

  @override
  String get setupImportHealthAndroid =>
      'Les courses de toute app synchronisée avec Santé Connect, dont Garmin et Samsung';

  @override
  String get setupImportHealthIos =>
      'Les séances de l\'Apple Watch et de toute app qui enregistre dans Apple Santé, dont Garmin';

  @override
  String get setupImportStravaDesc =>
      'Envoyez l\'archive que Strava vous transmet par e-mail, avec toutes les activités que vous avez enregistrées';

  @override
  String get setupDoneTitle => 'Tout est prêt';

  @override
  String get setupDoneHint =>
      'C\'est tout. Touchez « Ouvrir le tableau de bord » pour commencer à courir.';

  @override
  String get setupDoneHintGoal =>
      'C\'est tout. Créez un plan d\'entraînement pour votre objectif, ou ouvrez le tableau de bord pour commencer à courir.';

  @override
  String get privacyPrivateTitle => 'Privé';

  @override
  String get privacyPrivateSubtitle =>
      'Vous seul pouvez voir vos courses. Vous pourrez partager n\'importe quelle course plus tard.';

  @override
  String get privacyFollowersTitle => 'Abonnés';

  @override
  String get privacyFollowersSubtitle =>
      'Les personnes qui vous suivent voient vos nouvelles courses dans leur fil.';

  @override
  String get privacyPublicTitle => 'Public';

  @override
  String get privacyPublicSubtitle =>
      'Tout le monde peut trouver et consulter vos courses.';

  @override
  String get runStart => 'DÉMARRER';

  @override
  String get runStartA11yLabel => 'Démarrer la course';

  @override
  String get runChangeRoute => 'Changer de parcours';

  @override
  String get runShareLiveLink => 'Partager le lien en direct';

  @override
  String get runLiveShareArmed => 'Lien en direct partagé';

  @override
  String get runLiveShareNeedsSignIn =>
      'Connectez-vous pour partager un lien de suivi en direct.';

  @override
  String get runLiveShareNotStarted =>
      'Le suivi en direct n\'a pas pu démarrer — touchez Partager pour réessayer.';

  @override
  String get runLiveShareActive => 'En direct';

  @override
  String get runLiveShareActiveSemantics =>
      'Le partage en direct est actif. Touchez pour repartager le lien ou arrêter le partage.';

  @override
  String get runLiveShareSheetTitle => 'Partage en direct actif';

  @override
  String get runLiveShareReshare => 'Repartager le lien';

  @override
  String get runLiveShareStop => 'Arrêter le partage';

  @override
  String get runLiveShareExpectedReturn => 'Pas de retour à…';

  @override
  String get runExpectedReturnTitle => 'Pas de retour à…';

  @override
  String get runExpectedReturnIntro =>
      'Choisissez l\'heure à laquelle vous pensez avoir fini. Si cette activité est toujours en cours, vos contacts de sécurité confirmés recevront une alerte avec votre lien en direct.';

  @override
  String get runExpectedReturnServerNote =>
      'L\'échéance est conservée sur le serveur : elle vaut même si ce téléphone lâche. Elle disparaît à l\'enregistrement de l\'activité — une activité terminée sans réseau peut encore alerter jusqu\'à la synchronisation.';

  @override
  String runExpectedReturnOptionMinutes(int minutes) {
    return 'Dans $minutes min';
  }

  @override
  String runExpectedReturnOptionHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Dans $hours heures',
      one: 'Dans 1 heure',
    );
    return '$_temp0';
  }

  @override
  String runExpectedReturnBy(String time) {
    return 'De retour à $time';
  }

  @override
  String runExpectedReturnActive(String time) {
    return 'Alerte réglée sur $time.';
  }

  @override
  String get runExpectedReturnClear => 'Supprimer l\'alerte';

  @override
  String get runExpectedReturnSetToast => 'Alerte d\'heure de retour réglée.';

  @override
  String get runExpectedReturnClearedToast =>
      'Alerte d\'heure de retour supprimée.';

  @override
  String get runExpectedReturnFailed =>
      'Impossible de mettre à jour l\'alerte d\'heure de retour.';

  @override
  String get runExpectedReturnUnavailable =>
      'Serveur injoignable — impossible de régler l\'alerte d\'heure de retour.';

  @override
  String get runLiveShareStopped => 'Partage en direct arrêté';

  @override
  String get runLiveShareNoPingYet =>
      'Votre lien en direct n\'a encore envoyé aucune position — les spectateurs attendent toujours. Vérifiez votre signal.';

  @override
  String get runLiveShareEndedTitle => 'Partage en direct terminé';

  @override
  String get runLiveShareEndedBody =>
      'Le lien en direct n\'est plus mis à jour. Garder la course enregistrée publique pour que toute personne ayant le lien puisse la voir ? Sinon, elle suit votre visibilité par défaut.';

  @override
  String get runLiveShareKeepPublic => 'Garder publique';

  @override
  String get runLiveShareKeepPrivate => 'Garder privée';

  @override
  String get runTapToCancel => 'Touchez pour annuler';

  @override
  String get runLastRun => 'Dernière course';

  @override
  String get runCourseLoaded => 'Parcours chargé et prêt à courir.';

  @override
  String get runClearRouteTooltip => 'Retirer le parcours';

  @override
  String runFollowingRoute(String route) {
    return 'Parcours suivi : $route';
  }

  @override
  String runRouteRefused(String route) {
    return 'Une course est déjà en cours : $route n\'a pas été chargé.';
  }

  @override
  String runRouteDeleted(String route) {
    return '$route a été supprimé : la prochaine course ne le suivra pas.';
  }

  @override
  String get runCountdownDropRoute => 'Courir sans le parcours';

  @override
  String get runStopFollowingRoute => 'Ne plus suivre ce parcours';

  @override
  String get runRouteStopped => 'Plus aucun parcours suivi';

  @override
  String get runRouteOptions => 'Options du parcours';

  @override
  String get runRaceFallbackTitle => 'Course';

  @override
  String get runRaceArmed => 'Course armée';

  @override
  String get runRaceLive => 'Course EN DIRECT';

  @override
  String runRaceWaitingForGo(String label) {
    return '$label — en attente du GO';
  }

  @override
  String runRaceElapsedTapStart(String label, String elapsed) {
    return '$label — $elapsed écoulées · touchez Démarrer';
  }

  @override
  String get runComplete => 'Course terminée';

  @override
  String get runStatDistance => 'Distance';

  @override
  String get runStatTime => 'Temps';

  @override
  String get runStatMoving => 'En mouvement';

  @override
  String get runStatPace => 'Allure';

  @override
  String get runStatSpeed => 'Vitesse';

  @override
  String get runStatAvgPace => 'Allure moy.';

  @override
  String get runPausedChip => 'En pause';

  @override
  String get runStoppedChip => 'À l\'arrêt';

  @override
  String get runStatAvgSpeed => 'Vitesse moy.';

  @override
  String get runStatCalories => 'Calories';

  @override
  String get runStatElevation => 'Dénivelé';

  @override
  String get runStatSteps => 'Pas';

  @override
  String get runStatCadence => 'Cadence';

  @override
  String get runStatHeartRate => 'Fréq. cardiaque';

  @override
  String get runUnitKcal => 'kcal';

  @override
  String get runUnitSpm => 'ppm';

  @override
  String get runUnitBpm => 'bpm';

  @override
  String get runMutePaceCues => 'Couper les indications d\'allure';

  @override
  String get runPaceCuesMuted => 'Indications d\'allure coupées';

  @override
  String get runSynced => 'Synchronisé';

  @override
  String get runSyncing => 'Synchronisation…';

  @override
  String get runHeartRateNotSaved =>
      'La fréquence cardiaque de cette activité n\'a pas été enregistrée : Threkir ne conserve la fréquence cardiaque qu\'avec votre consentement aux données de santé.';

  @override
  String get runDone => 'Terminé';

  @override
  String get runDiscardA11yLabel => 'Abandonner la course';

  @override
  String get runDiscardA11yHint =>
      'Supprime l\'enregistrement en cours sans l\'enregistrer';

  @override
  String get runStopA11yLabel => 'Arrêter et enregistrer la course';

  @override
  String get runStopA11yHint =>
      'Termine l\'enregistrement et enregistre la course';

  @override
  String get runHoldToStopRunA11yHint => 'Maintenir pour arrêter la course';

  @override
  String get runHoldToStopHint => 'Maintenir pour arrêter';

  @override
  String get runResumeA11yLabel => 'Reprendre la course';

  @override
  String get runPauseA11yLabel => 'Mettre en pause';

  @override
  String get runResumeA11yHint => 'Reprend l\'enregistrement en pause';

  @override
  String get runPauseA11yHint =>
      'Met l\'enregistrement en pause sans le terminer';

  @override
  String get runMarkLapA11yLabel => 'Marquer un tour';

  @override
  String runMarkLapWithCountA11yLabel(int count) {
    return 'Marquer un tour, $count jusqu\'ici';
  }

  @override
  String get runMarkLapA11yHint => 'Enregistre le temps intermédiaire actuel';

  @override
  String get runCollapseStatsPanel => 'Réduire le panneau de stats';

  @override
  String get runExpandStatsPanel => 'Agrandir le panneau de stats';

  @override
  String runStatsPageA11yLabel(int page, int total) {
    return 'Page de stats $page sur $total';
  }

  @override
  String get runStatsNextPageA11yHint => 'Affiche les stats suivantes';

  @override
  String runRouteRemaining(String distance) {
    return '$distance restant';
  }

  @override
  String runOffRoute(String distance) {
    return 'Hors parcours — à $distance';
  }

  @override
  String get runPermissionRevoked => 'Autorisation de localisation révoquée';

  @override
  String get runGpsLost => 'Signal GPS perdu — sortez à découvert';

  @override
  String get runWeakGps => 'GPS faible — distance en pause';

  @override
  String get runWeakGpsApproximate =>
      'Position approximative — distance en pause';

  @override
  String get runTurnOnPreciseLocation => 'Activer la position exacte';

  @override
  String get runA11yStarted => 'Course démarrée';

  @override
  String runA11yStartingIn(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Départ dans $seconds secondes. Touchez pour annuler.',
      one: 'Départ dans $seconds seconde. Touchez pour annuler.',
    );
    return '$_temp0';
  }

  @override
  String get runA11yResumed => 'Course reprise';

  @override
  String get runA11yPaused => 'Course en pause';

  @override
  String get runA11yFinished => 'Course terminée';

  @override
  String runLapMarked(int count) {
    return 'Tour $count marqué';
  }

  @override
  String get runDiscardDialogTitle => 'Abandonner la course ?';

  @override
  String get runDiscardDialogBody => 'Votre progression sera perdue.';

  @override
  String get runKeepRunning => 'Continuer à courir';

  @override
  String get runDiscard => 'Abandonner';

  @override
  String get runPauseCaption => 'Pause';

  @override
  String get runLapCaption => 'Tour';

  @override
  String get runDiscardCaption => 'Abandonner';

  @override
  String get runResumeDialogTitle => 'Reprendre votre course ?';

  @override
  String runResumeDialogBody(String distance, String duration) {
    return 'Une course d\'une session précédente est toujours en cours ($distance, $duration). Reprenez l\'enregistrement là où vous vous êtes arrêté, terminez-la maintenant ou supprimez-la.';
  }

  @override
  String get runResumeAction => 'Reprendre';

  @override
  String get runResumeFinishAction => 'Terminer maintenant';

  @override
  String get runResumedBanner => 'Course reprise.';

  @override
  String get runResumeSavedBanner => 'Course précédente enregistrée.';

  @override
  String get runResumeDiscardedBanner => 'Course précédente supprimée.';

  @override
  String runRecoveryRecoveredBanner(String distance, String duration) {
    return 'Course inachevée d\'une session précédente enregistrée ($distance, $duration).';
  }

  @override
  String runRecoveryDiscardedBanner(String distance, String duration) {
    return 'Enregistrement inachevé d\'une session précédente supprimé ($distance, $duration).';
  }

  @override
  String get runWorkoutNoStructure =>
      'Cette séance n\'a aucune structure exécutable.';

  @override
  String get runWorkoutPlanChanged =>
      'Votre plan a changé. Vérifiez la séance du jour, puis recommencez.';

  @override
  String get runWorkoutPacesUnread =>
      'Impossible de charger les allures de votre plan : certaines étapes n\'ont pas d\'allure cible.';

  @override
  String runWorkoutLoaded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count étapes',
      one: '$count étape',
    );
    return 'Séance chargée · $_temp0';
  }

  @override
  String runWorkoutLoadedTitle(String title) {
    return 'Séance chargée : $title';
  }

  @override
  String get runUnloadWorkoutTooltip => 'Retirer la séance';

  @override
  String get runAbandonWorkoutTitle => 'Abandonner la séance ?';

  @override
  String get runAbandonWorkoutBody =>
      'Le plan structuré s\'arrête ici ; l\'enregistrement continue en course libre. Vous pouvez arrêter à tout moment pour enregistrer ce que vous avez fait.';

  @override
  String get runAbandon => 'Abandonner';

  @override
  String get runNotificationsOffHint =>
      'Les notifications sont désactivées — la notification de course en direct ne s\'affichera pas. L\'enregistrement fonctionne quand même.';

  @override
  String get runSettings => 'Réglages';

  @override
  String get runOpenSettings => 'Ouvrir les réglages';

  @override
  String get runNotNow => 'Pas maintenant';

  @override
  String get runShareSubject => 'Suivez-moi en direct';

  @override
  String runCouldNotShareLink(String error) {
    return 'Impossible de partager le lien en direct : $error';
  }

  @override
  String get runHrStrapLostReconnecting =>
      'Ceinture cardio perdue — reconnexion…';

  @override
  String get runHrStrapReconnected => 'Ceinture cardio reconnectée';

  @override
  String get runHrStrapLostNoHr =>
      'Ceinture cardio perdue — l\'enregistrement continue sans FC.';

  @override
  String get runHrStrapNotFound =>
      'Ceinture cardio introuvable — mettez-la, puis reconnectez.';

  @override
  String get runReconnect => 'Reconnecter';

  @override
  String get runHrStrapStillNotFound =>
      'Toujours pas de ceinture — l\'enregistrement continue sans FC.';

  @override
  String get runTreadmillModeLabel => 'Mode tapis de course';

  @override
  String runTreadmillModeSpeed(String speed) {
    return 'Tapis $speed';
  }

  @override
  String get runTreadmillLostReconnecting =>
      'Tapis de course perdu, reconnexion…';

  @override
  String get runTreadmillReconnected => 'Tapis de course reconnecté';

  @override
  String get runTreadmillLostFallback =>
      'Tapis de course perdu — distance basculée sur le GPS';

  @override
  String get runTreadmillNotFound => 'Impossible de joindre le tapis de course';

  @override
  String get runTreadmillConnecting => 'Connexion au tapis de course…';

  @override
  String get runTreadmillNoBeltData =>
      'Aucune donnée du tapis — distance via GPS';

  @override
  String get runSaveFailedRelaunch =>
      'Impossible d\'enregistrer localement. Relancez l\'app pour récupérer.';

  @override
  String get runSyncFailedSaveOffline =>
      'Enregistré hors ligne. Synchronisez depuis Courses.';

  @override
  String get runSavedOffline => 'Enregistré hors ligne.';

  @override
  String get runSavedForItsAccount =>
      'Course enregistrée. Connectez-vous au compte avec lequel elle a été lancée pour la voir.';

  @override
  String get runNotKeptAccountDeleted =>
      'Course non conservée. Le compte avec lequel elle a été lancée a été supprimé.';

  @override
  String runSplitTick(String distance, String pace) {
    return '$distance — $pace';
  }

  @override
  String get runGpsNoServiceSettings =>
      'Pas de GPS — le suivi démarrera quand la localisation sera activée.';

  @override
  String get runGpsBlockedSettings =>
      'Pas de GPS — autorisation bloquée. Activez-la pour enregistrer la trace.';

  @override
  String get runGpsPermissionPending =>
      'Pas de GPS — le suivi démarrera quand l\'autorisation sera accordée.';

  @override
  String get runNoGpsStartTitle => 'Démarrer sans GPS ?';

  @override
  String get runNoGpsStartServicesOffBody =>
      'La localisation est désactivée sur ce téléphone : cette course n\'enregistrerait que le temps — ni parcours, ni distance, ni allure.';

  @override
  String get runNoGpsStartPermissionBody =>
      'L\'accès à la localisation est désactivé pour cette app : cette course n\'enregistrerait que le temps — ni parcours, ni distance, ni allure.';

  @override
  String get runNoGpsStartTimeOnly => 'Enregistrer le temps seul';

  @override
  String get runPreRunLocationOffTitle => 'La localisation est désactivée';

  @override
  String get runPreRunLocationOffBody =>
      'Activez la localisation pour enregistrer votre trace GPS, votre distance et votre allure. Sans elle, une course n\'enregistre que le temps.';

  @override
  String get runPreRunTurnOnLocation => 'Activer la localisation';

  @override
  String get runPreRunPermissionTitle => 'Accès à la localisation requis';

  @override
  String get runPreRunPermissionBody =>
      'Autorisez l\'accès à la localisation pour enregistrer votre trace GPS, votre distance et votre allure. Sans lui, une course n\'enregistre que le temps.';

  @override
  String get runPreRunAllowLocation => 'Autoriser la localisation';

  @override
  String get runPreRunPermissionBlockedTitle =>
      'L\'accès à la localisation est bloqué';

  @override
  String get runPreRunPermissionBlockedBody =>
      'L\'accès à la localisation est désactivé pour cette app. Autorisez-le dans les réglages du téléphone pour enregistrer votre trace GPS, votre distance et votre allure. Sans lui, une course n\'enregistre que le temps.';

  @override
  String get runPreRunSearching => 'Recherche du signal GPS…';

  @override
  String get runPreRunSearchingHint =>
      'Avec une vue dégagée sur le ciel, le signal GPS est capté plus vite. Vous pouvez démarrer maintenant : la trace GPS et la distance commencent au premier signal.';

  @override
  String get runPreRunSearchingCanStart =>
      'Recherche du signal GPS · vous pouvez démarrer';

  @override
  String get runPreRunIndoorsLink => 'Vous courez en intérieur ?';

  @override
  String get runPreRunIndoorsArmed =>
      'Course en intérieur : sans carte, distance d\'après vos pas';

  @override
  String get runPreRunIndoorsArmedBelt =>
      'Course en intérieur : distance d\'après le tapis de course';

  @override
  String get runPreRunIndoorsArmedNoSteps =>
      'Course en intérieur : temps seul tant que l\'accès « Activité physique » n\'est pas autorisé';

  @override
  String get runPreRunIndoorsArmedTimeOnly =>
      'En intérieur : sans carte, temps seul';

  @override
  String get runPreRunIndoorsChip => 'Course en intérieur';

  @override
  String get runPreRunIndoorsUndo => 'Annuler';

  @override
  String runPreRunGpsWeak(String accuracy) {
    return 'GPS faible · ±$accuracy';
  }

  @override
  String runPreRunGpsWeakA11y(String accuracy) {
    return 'GPS faible, précis à $accuracy près';
  }

  @override
  String runPreRunGpsReady(String accuracy) {
    return 'GPS prêt · ±$accuracy';
  }

  @override
  String runPreRunGpsReadyA11y(String accuracy) {
    return 'GPS prêt, précis à $accuracy près';
  }

  @override
  String get runPreRunMapFailedTitle => 'La carte n\'a pas pu se charger';

  @override
  String get runPreRunMapFailedBody =>
      'L\'enregistrement fonctionne quand même.';

  @override
  String get runPreRunMapRetry => 'Réessayer';

  @override
  String get runPreRunActivityOff =>
      'L\'accès « Activité physique » est désactivé : les pas, la cadence et la distance en intérieur ne seront pas enregistrés.';

  @override
  String get runPreRunAllow => 'Autoriser';

  @override
  String runPreRunLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count éléments limitent cette course',
      one: '$count élément limite cette course',
    );
    return '$_temp0';
  }

  @override
  String get runPreRunDontRemind => 'Ne plus me le rappeler';

  @override
  String get runPreRunActivityTitle => '« Activité physique » est désactivée';

  @override
  String get runPreRunNotificationsTitle =>
      'Les notifications sont désactivées';

  @override
  String get runNoDistanceTitle => 'Aucune distance enregistrée';

  @override
  String get runNoDistanceBody =>
      'Cette course n\'a reçu ni position GPS ni distance par les pas. L\'enregistrer avec le temps seul, ou l\'abandonner ?';

  @override
  String get runNoDistanceSaveTimeOnly => 'Garder le temps seul';

  @override
  String get runBackgroundLocationPaused =>
      'La distance hors écran n\'a pas été comptée, mais le temps, si. Réglez la localisation sur « Toujours autoriser ».';

  @override
  String get runPreciseLocationOff =>
      'La position exacte est désactivée — la carte et la distance GPS de cette course seront absentes ou très imprécises, mais le chrono continue d\'enregistrer. Activez la position exacte dans les réglages du téléphone pour une trace précise.';

  @override
  String get runGpsSensorFailed =>
      'Enregistrement sans GPS — impossible de démarrer le capteur.';

  @override
  String get runWorkoutAbandonedBand => 'Séance abandonnée · course libre';

  @override
  String get runWorkoutCompleteBand =>
      'Séance terminée · touchez stop pour enregistrer';

  @override
  String runWorkoutStepHeader(String label, String target, String pace) {
    return '$label · $target @ $pace';
  }

  @override
  String runWorkoutStepHeaderUnpaced(String label, String target) {
    return '$label · $target';
  }

  @override
  String runWorkoutStepCounter(int current, int total) {
    return '$current/$total';
  }

  @override
  String get runWorkoutRewind => 'Reculer';

  @override
  String get runWorkoutSkip => 'Passer';

  @override
  String get runWorkoutAbandon => 'Abandonner';

  @override
  String get workoutPaceOnPace => 'Dans l\'allure';

  @override
  String get workoutPaceAhead => 'En avance sur l\'allure';

  @override
  String get workoutPaceBehind => 'En retard sur l\'allure';

  @override
  String get workoutPaceWayAhead => 'Nettement en avance sur l\'allure';

  @override
  String get workoutPaceWayBehind => 'Nettement en retard sur l\'allure';

  @override
  String get runWorkoutMoreActions => 'Autres actions de la séance';

  @override
  String runWorkoutRemainingDistance(String distance) {
    return 'encore $distance';
  }

  @override
  String runWorkoutRemainingDuration(String duration) {
    return '$duration restant';
  }

  @override
  String get historyRangeToday => 'Aujourd\'hui';

  @override
  String get historyRangeWeek => 'Cette semaine';

  @override
  String get historyRangeMonth => '30 derniers jours';

  @override
  String get historyRangeYear => 'Cette année';

  @override
  String get historyRangeAll => 'Tout l\'historique';

  @override
  String get historyRangeCustom => 'Personnalisé…';

  @override
  String historyRangeFrom(String date) {
    return 'À partir du $date';
  }

  @override
  String historyRangeUntil(String date) {
    return 'Jusqu\'au $date';
  }

  @override
  String historyCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return '$_temp0';
  }

  @override
  String get historyDateRangeTooltip => 'Plage de dates';

  @override
  String get historySortTooltip => 'Trier';

  @override
  String get historySortNewest => 'Plus récentes d\'abord';

  @override
  String get historySortOldest => 'Plus anciennes d\'abord';

  @override
  String get historySortLongest => 'Distance la plus longue';

  @override
  String get historySortFastest => 'Meilleure allure';

  @override
  String historySyncTooltip(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Synchroniser $count courses',
      one: 'Synchroniser $count course',
    );
    return '$_temp0';
  }

  @override
  String get historyRefreshTooltip => 'Actualiser depuis le cloud';

  @override
  String get historyOfflineTooltip => 'Hors ligne';

  @override
  String historySelectionTitle(int count) {
    return '$count sélectionnée(s)';
  }

  @override
  String get historySelectAllTooltip => 'Tout sélectionner';

  @override
  String get historyClearSelectionTooltip => 'Effacer';

  @override
  String get historyDeleteTooltip => 'Supprimer';

  @override
  String get historyCancelTooltip => 'Annuler';

  @override
  String get historyAddRun => 'Ajouter une course';

  @override
  String get historyAddPastRun => 'Saisir une course';

  @override
  String historyEmptyBodyRunPrimary(String button) {
    return 'Touchez $button pour en enregistrer une, ou ajoutez-en une déjà terminée';
  }

  @override
  String historyLoadMore(int count) {
    return 'Charger $count de plus';
  }

  @override
  String get historyNoMatch => 'Aucune course ne correspond à ces filtres';

  @override
  String get historyKindAll => 'Tout';

  @override
  String get historyKindRuns => 'Courses';

  @override
  String get historyKindLifts => 'Muscu';

  @override
  String get historyKindMeals => 'Repas';

  @override
  String get historyModalityLoadFailed =>
      'Impossible de charger vos séances de muscu et vos repas';

  @override
  String get historyViewAll => 'Tout voir';

  @override
  String get historyToday => 'Aujourd\'hui';

  @override
  String get historyYesterday => 'Hier';

  @override
  String historySetCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n séries',
      one: '$n série',
    );
    return '$_temp0';
  }

  @override
  String historyKcal(int n) {
    return '$n kcal';
  }

  @override
  String get historyTimelineEmpty =>
      'Rien d\'enregistré dans cette vue pour l\'instant.';

  @override
  String get historyClearFilters => 'Effacer les filtres';

  @override
  String get historyEmptyTitle => 'Aucune course pour l\'instant';

  @override
  String get historyFilterAll => 'Toutes';

  @override
  String get historySourceAll => 'Toutes les sources';

  @override
  String historySourceLabel(String source) {
    return 'Source : $source';
  }

  @override
  String get historySourceFilterTooltip => 'Filtrer par source';

  @override
  String get historySourceRecorded => 'Enregistrée';

  @override
  String get historySourceWatch => 'Montre';

  @override
  String get historySourceStrava => 'Strava';

  @override
  String get historySourceParkrun => 'parkrun';

  @override
  String get historySourceHealthKit => 'Apple Santé';

  @override
  String get historySourceHealthConnect => 'Santé Connect';

  @override
  String get historyRangePickerTitle => 'Sélectionner les dates';

  @override
  String get historyRangeStart => 'Début';

  @override
  String get historyRangeEnd => 'Fin';

  @override
  String get historyRangeTapDate => 'Touchez une date';

  @override
  String get historyRangeApply => 'Appliquer';

  @override
  String get historyRangeClear => 'Effacer';

  @override
  String get historyPrevMonth => 'Mois précédent';

  @override
  String get historyNextMonth => 'Mois suivant';

  @override
  String get historyPrevYear => 'Année précédente';

  @override
  String get historyNextYear => 'Année suivante';

  @override
  String historyDeleteConfirmTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Supprimer $count courses ?',
      one: 'Supprimer $count course ?',
    );
    return '$_temp0';
  }

  @override
  String get historyDeleteConfirmBody => 'Cette action est irréversible.';

  @override
  String get historyDelete => 'Supprimer';

  @override
  String get historyUnsyncedRowSemantics => 'pas encore synchronisée';

  @override
  String get historyBlockedRowSemantics => 'impossible à téléverser';

  @override
  String get historyBlockedRowTooltip => 'Impossible à téléverser';

  @override
  String historyBlockedTooltip(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses ne peuvent pas être téléversées',
      one: '$count course ne peut pas être téléversée',
    );
    return '$_temp0';
  }

  @override
  String historySyncBlocked(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses ne peuvent pas être téléversées et ne seront pas réessayées. Ouvrez chacune d\'elles pour choisir la suite.',
      one:
          '$count course ne peut pas être téléversée et ne sera pas réessayée. Ouvrez-la pour choisir la suite.',
    );
    return '$_temp0';
  }

  @override
  String get runDetailBlockedDropTrack => 'Téléverser sans la trace';

  @override
  String get runDetailBlockedExport => 'Exporter une copie';

  @override
  String get runDetailBlockedTitle =>
      'Cette course ne peut pas être téléversée';

  @override
  String runDetailBlockedTrackTooLarge(int waypoints) {
    String _temp0 = intl.Intl.pluralLogic(
      waypoints,
      locale: localeName,
      other: '$waypoints points',
      one: '$waypoints point',
    );
    return 'Sa trace GPS ($_temp0) dépasse ce que le stockage cloud peut contenir : réessayer ne fonctionnera jamais. Tout le reste de la course — distance, temps, allure, dénivelé — peut encore être enregistré.';
  }

  @override
  String get runDetailDropTrackBody =>
      'La trace est supprimée de cet appareil et la course est téléversée sans carte. Sa distance, son temps, son allure et son dénivelé restent inchangés. Exportez-en une copie d\'abord si vous souhaitez la conserver.';

  @override
  String get runDetailDropTrackConfirm => 'Téléverser sans elle';

  @override
  String get runDetailDropTrackDone =>
      'Trace supprimée. La course sera synchronisée au prochain cycle.';

  @override
  String get runDetailDropTrackFailed =>
      'Impossible de supprimer la trace. Veuillez réessayer.';

  @override
  String get runDetailDropTrackTitle => 'Téléverser sans la trace GPS ?';

  @override
  String get historyQueuedToSync => 'En attente de synchronisation';

  @override
  String get historySignInToSync =>
      'Connectez-vous depuis l\'onglet Vous pour synchroniser les courses';

  @override
  String get historyRefreshFailed =>
      'Impossible d\'actualiser — vérifiez votre connexion';

  @override
  String get historyLoadMoreFailed => 'Impossible de charger plus de courses';

  @override
  String historySyncPartial(int synced, int total, String error) {
    return '$synced/$total synchronisées. $error';
  }

  @override
  String historySyncTrackFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Les cartes de $count courses n\'ont pas pu être téléversées.',
      one: 'La carte de $count course n\'a pas pu être téléversée.',
    );
    return '$_temp0';
  }

  @override
  String historySyncImportsWaiting(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses importées sont en attente, car l\'app n\'a pas pu vérifier si elles sont déjà dans votre compte.',
      one:
          '$count course importée est en attente, car l\'app n\'a pas pu vérifier si elle est déjà dans votre compte.',
    );
    return '$_temp0';
  }

  @override
  String historySyncRefused(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Le serveur n\'a pas accepté $count courses. Si cela se reproduit, ouvrez chaque course et vérifiez ses informations.',
      one:
          'Le serveur n\'a pas accepté $count course. Si cela se reproduit, ouvrez la course et vérifiez ses informations.',
    );
    return '$_temp0';
  }

  @override
  String historySyncUnconfirmed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses ont été envoyées, mais l\'app n\'a pas pu vérifier qu\'elles sont bien arrivées.',
      one:
          '$count course a été envoyée, mais l\'app n\'a pas pu vérifier qu\'elle est bien arrivée.',
    );
    return '$_temp0';
  }

  @override
  String historySyncUnsent(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses n\'ont pas encore été téléversées.',
      one: '$count course n\'a pas encore été téléversée.',
    );
    return '$_temp0';
  }

  @override
  String historySyncSeveralReasons(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses attendent encore d\'être téléversées, pour des raisons différentes.',
      one: '$count course attend encore d\'être téléversée.',
    );
    return '$_temp0';
  }

  @override
  String get historySyncTriesAgain =>
      'Tout est encore sur ce téléphone, et l\'app réessaiera d\'elle-même.';

  @override
  String historySyncHeartRate(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'La fréquence cardiaque de $count courses importées n\'a pas pu être téléversée. Elle est encore sur ce téléphone.',
      one:
          'La fréquence cardiaque de $count course importée n\'a pas pu être téléversée. Elle est encore sur ce téléphone.',
    );
    return '$_temp0';
  }

  @override
  String get historySyncHeartRateRetrying =>
      'L\'app réessaie une fois de plus.';

  @override
  String historySyncAllDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Les $count courses synchronisées',
      one: '$count course synchronisée',
    );
    return '$_temp0';
  }

  @override
  String historyDeletePartial(int deleted, int queued) {
    return '$deleted supprimée(s) ; $queued en attente — nouvelle tentative une fois en ligne.';
  }

  @override
  String historyDeleteDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses supprimées',
      one: '$count course supprimée',
    );
    return '$_temp0';
  }

  @override
  String get addRunTitle => 'Ajouter une course';

  @override
  String get addRunSectionWhen => 'Quand';

  @override
  String get addRunSectionActivity => 'Activité';

  @override
  String get addRunSectionRoute => 'Itinéraire (facultatif)';

  @override
  String get addRunSectionDistance => 'Distance';

  @override
  String get addRunSectionDuration => 'Durée';

  @override
  String get durationFieldHours => 'Heures';

  @override
  String get durationFieldMinutes => 'Minutes';

  @override
  String get durationFieldSeconds => 'Secondes';

  @override
  String get addRunSectionTitle => 'Titre (facultatif)';

  @override
  String get addRunSectionNotes => 'Notes (facultatif)';

  @override
  String get addRunClearRoute => 'Effacer l\'itinéraire';

  @override
  String get addRunSearchRoutes => 'Rechercher des itinéraires enregistrés';

  @override
  String get addRunNoRoutes =>
      'Aucun itinéraire enregistré — créez-en ou importez-en un pour l\'associer ici';

  @override
  String get addRunBuildRoute => 'Créer un itinéraire';

  @override
  String get addRunImportRoute => 'Importer un fichier';

  @override
  String get addRunDistanceInvalid => 'Saisissez une distance supérieure à 0';

  @override
  String get addRunDurationInvalid => 'Saisissez une durée';

  @override
  String get addRunTitleHint => 'ex. Boucle du midi';

  @override
  String get addRunNotesHint => 'Comment c\'était ?';

  @override
  String get addRunSaveButton => 'Enregistrer la course';

  @override
  String addRunSaveFailed(String error) {
    return 'Échec de l\'enregistrement de la course : $error';
  }

  @override
  String get addRunSaved => 'Course ajoutée à l\'historique';

  @override
  String get runDetailDnfBadge => 'DNF';

  @override
  String get runDetailIncompleteBadge => 'Incomplète';

  @override
  String get runDetailIncompleteTooltip =>
      'Votre montre a redémarré en pleine course. Ces totaux ne correspondent qu\'à ce qu\'elle avait enregistré jusque-là, pas à toute l\'activité.';

  @override
  String get runDetailEditTooltip => 'Modifier la course';

  @override
  String get runDetailShareTooltip => 'Partager la course';

  @override
  String get runDetailMoreTooltip => 'Plus';

  @override
  String get runDetailSaveAsRoute => 'Enregistrer comme itinéraire';

  @override
  String get runDetailDeleteRun => 'Supprimer la course';

  @override
  String get runDetailReportRun => 'Signaler la course';

  @override
  String get runDetailEditTitle => 'Modifier la course';

  @override
  String get runDetailFieldTitle => 'Titre';

  @override
  String get runDetailFieldNotes => 'Notes';

  @override
  String get runDetailFieldDistance => 'Distance';

  @override
  String get runDetailFieldDuration => 'Durée';

  @override
  String get runDetailMarkDnf => 'Marquer comme DNF';

  @override
  String get runDetailMarkDnfSubtitle =>
      'Exclut cette course des records personnels';

  @override
  String get runDetailEditInvalid =>
      'Saisissez une distance et une durée valides';

  @override
  String get runDetailEditFiguresHaveTrack =>
      'La distance et la durée n\'ont pas été modifiées, car cette course a maintenant une trace GPS.';

  @override
  String get runDetailEditFailed =>
      'Impossible d\'enregistrer vos modifications. Veuillez réessayer.';

  @override
  String get runDetailSave => 'Enregistrer';

  @override
  String get runDetailCancel => 'Annuler';

  @override
  String get runDetailDelete => 'Supprimer';

  @override
  String get runDetailLoadingGps => 'Chargement des données GPS…';

  @override
  String get runDetailGpsUnavailable => 'Aucune trace GPS hors ligne';

  @override
  String get runDetailPauseReplay => 'Mettre en pause la relecture';

  @override
  String get runDetailReplay => 'Rejouer cette course';

  @override
  String get runDetailStatElevGain => 'Dénivelé +';

  @override
  String get runDetailStatElevLoss => 'Dénivelé -';

  @override
  String get runDetailStatHrCoverage => 'Couverture FC';

  @override
  String runDetailHrCoveragePercent(int pct) {
    return '$pct %';
  }

  @override
  String runDetailHrCoverageOnly(int pct) {
    return '$pct % couvert';
  }

  @override
  String get runDetailStatAvgHr => 'FC moy.';

  @override
  String get runDetailStatAgeGrade => 'Indice d\'âge';

  @override
  String get runDetailStatGradeAdjPace => 'Allure corrigée';

  @override
  String get runDetailSectionElevation => 'Dénivelé';

  @override
  String elevationChartSummary(
    String distance,
    String min,
    String max,
    String gain,
  ) {
    return 'Profil d\'altitude sur $distance : point le plus bas $min, point le plus haut $max, $gain de dénivelé positif';
  }

  @override
  String elevationChartSummaryNoGain(String distance, String min, String max) {
    return 'Profil d\'altitude sur $distance : point le plus bas $min, point le plus haut $max';
  }

  @override
  String elevationChartPoint(String elevation, String distance) {
    return '$elevation à $distance';
  }

  @override
  String get runDetailPaceBandFaster => 'Plus rapide';

  @override
  String get runDetailPaceBandSlower => 'Plus lent';

  @override
  String get runDetailMapPaceColours => 'Couleurs d\'allure';

  @override
  String get runDetailSectionLaps => 'Tours';

  @override
  String runDetailLapNumber(int number) {
    return 'Tour $number';
  }

  @override
  String get runDetailSectionRunningDynamics => 'Dynamique de course';

  @override
  String get runDetailDynVerticalOsc => 'Oscillation verticale';

  @override
  String get runDetailDynGroundContact => 'Contact au sol';

  @override
  String get runDetailDynStrideLength => 'Longueur de foulée';

  @override
  String get runDetailDynAvgPower => 'Puissance moy.';

  @override
  String get runDetailSectionRouteHistory => 'Historique de l\'itinéraire';

  @override
  String get runDetailThisRoute => 'cet itinéraire';

  @override
  String runDetailPersonalBest(String route) {
    return 'Record personnel sur $route';
  }

  @override
  String runDetailBehindPb(String delta) {
    return '$delta derrière le record';
  }

  @override
  String runDetailAttemptOf(int rank, int total, String pb) {
    return 'Tentative $rank sur $total  —  Record : $pb';
  }

  @override
  String get runDetailSectionBestEfforts => 'Meilleures performances';

  @override
  String get runDetailSectionHeartRateZones => 'Zones de fréquence cardiaque';

  @override
  String get runDetailHrAvg => 'Moy.';

  @override
  String get runDetailHrMin => 'Min';

  @override
  String get runDetailHrMax => 'Max';

  @override
  String runDetailZoneRow(int number, String label) {
    return 'Zone $number · $label';
  }

  @override
  String get runDetailHrDisclaimer =>
      'Les zones utilisent une FC max estimée selon l\'âge. Si vous prenez un traitement qui agit sur la fréquence cardiaque (p. ex. des bêtabloquants) ou si vous avez mesuré votre FC max, définissez-la pour des zones précises.';

  @override
  String get runDetailHrDisclaimerAction => 'Définir la FC max';

  @override
  String get runDetailSectionSplits => 'Splits';

  @override
  String get runDetailNoGpsForSplits => 'Aucune donnée GPS pour les splits';

  @override
  String runDetailRunTooShortSplit(String unit) {
    return 'Course trop courte pour un split complet de $unit';
  }

  @override
  String get runDetailPacing => 'Gestion de l\'allure';

  @override
  String get runDetailPacingFirstHalf => 'Première moitié';

  @override
  String get runDetailPacingSecondHalf => 'Seconde moitié';

  @override
  String get runDetailPacingNegative => 'Négatif split';

  @override
  String get runDetailPacingEven => 'Allure régulière';

  @override
  String get runDetailPacingPositive => 'Positif split';

  @override
  String runDetailPacingFaster(String delta) {
    return '$delta plus rapide sur la seconde moitié';
  }

  @override
  String runDetailPacingSlower(String delta) {
    return '$delta plus lent sur la seconde moitié';
  }

  @override
  String get runDetailPacingHeld => 'Régulier sur les deux moitiés';

  @override
  String get runDetailPacingGapNegative =>
      'Corrigé du dénivelé, vous avez accéléré sur la seconde moitié.';

  @override
  String get runDetailPacingGapEven =>
      'Corrigé du dénivelé, votre effort a été régulier sur les deux moitiés.';

  @override
  String get runDetailPacingGapPositive =>
      'Corrigé du dénivelé, vous avez ralenti sur la seconde moitié.';

  @override
  String get runDetailStrategyTitle => 'Stratégie d\'allure';

  @override
  String runDetailStrategyGoal(String time) {
    return 'Objectif $time';
  }

  @override
  String get runDetailStrategyColPhase => 'Phase';

  @override
  String get runDetailStrategyColTarget => 'Cible';

  @override
  String get runDetailStrategyNotReached => 'non atteinte';

  @override
  String get runDetailStrategyPartial => 'partielle';

  @override
  String get runDetailStrategyOnPace => 'dans le rythme';

  @override
  String get runDetailStrategyVerdictOnPlan => 'Conforme au plan';

  @override
  String get runDetailStrategyVerdictWentOutTooFast => 'Départ trop rapide';

  @override
  String get runDetailStrategyVerdictFaded => 'Fin en baisse';

  @override
  String get runDetailStrategyVerdictNegativeSplit =>
      'Fin plus forte que prévu';

  @override
  String get runDetailStrategyVerdictFasterThanPlan => 'Plus rapide que prévu';

  @override
  String get runDetailStrategyVerdictSlowerThanPlan => 'Plus lent que prévu';

  @override
  String get runDetailStrategyAverageBasis =>
      'Aucun temps visé n\'a été défini : chaque cible reprend le profil du plan à votre allure moyenne.';

  @override
  String get runDetailStrategyNoTrack =>
      'Cette course n\'a pas de trace GPS horodatée : ses phases ne peuvent pas être évaluées.';

  @override
  String get runDetailStrategyNoGoal =>
      'Aucun temps visé n\'a été défini : un plan à allure régulière en une seule phase n\'a rien à quoi se comparer.';

  @override
  String runDetailStrategyStoppedShort(String distance, String planned) {
    return 'Terminée à $distance sur les $planned prévus : les phases suivantes n\'ont pas été courues.';
  }

  @override
  String get runDetailStrategyBand =>
      'Une phase à moins de 1,5 % de son allure cible est considérée dans la cible ; les arrêts sont exclus.';

  @override
  String get runDetailGapColumn => 'Corrigée';

  @override
  String get runDetailGapColumnHint =>
      'L\'allure corrigée est l\'allure sur le plat qui aurait coûté le même effort que les côtes réellement parcourues.';

  @override
  String get runDetailSectionSegments => 'Segments';

  @override
  String get runDetailParkCourses => 'Parcours de parc de cette course';

  @override
  String runDetailParkCourseRank(String rank, String season) {
    return 'N° $rank en $season';
  }

  @override
  String runDetailParkCourseMonthRank(String rank, String month) {
    return 'N° $rank en $month';
  }

  @override
  String runDetailParkCourseRanks(
    String monthRank,
    String month,
    String seasonRank,
    String season,
  ) {
    return 'N° $monthRank en $month, n° $seasonRank en $season';
  }

  @override
  String get runDetailParkCoursesLoadFailed =>
      'Impossible de charger vos temps sur parcours de parc.';

  @override
  String get runDetailCourseTimePending =>
      'Votre temps sur le parcours n\'est pas encore prêt. Il s\'affichera ici une fois cette course envoyée et vérifiée.';

  @override
  String get runDetailCourseTimeNotStarted =>
      'Pas de temps sur le parcours pour cette course. Le chrono n\'a jamais démarré, car vous n\'êtes pas parti de l\'intérieur de la zone de départ.';

  @override
  String get runDetailParkCourseOpenFailed =>
      'Impossible d\'ouvrir ce parcours.';

  @override
  String get runDetailSaveAsRouteTitle => 'Enregistrer comme itinéraire';

  @override
  String get runDetailSaveAsRouteBody =>
      'Enregistrez cette trace GPS comme itinéraire que vous pourrez suivre à nouveau.';

  @override
  String get runDetailRouteNameLabel => 'Nom de l\'itinéraire';

  @override
  String get runDetailMapFileMissing =>
      'Le fichier de la carte de cette course est manquant';

  @override
  String get runDetailNoGpsTrack => 'Aucune trace GPS pour cette course';

  @override
  String get runDetailNoTrackToSave =>
      'Cette course n\'a pas de trace GPS à enregistrer comme itinéraire';

  @override
  String runDetailRouteLinked(String route) {
    return 'Associée à $route';
  }

  @override
  String get runDetailRouteLinkFailed => 'Impossible d\'associer l\'itinéraire';

  @override
  String get runDetailReSnapping => 'Réajustement aux routes…';

  @override
  String runDetailRematchFailed(String error) {
    return 'Échec du réajustement : $error';
  }

  @override
  String get runDetailRecalculateDistance => 'Recalculer la distance';

  @override
  String get runDetailRecalculateDistanceDialogTitle =>
      'Recalculer la distance ?';

  @override
  String get runDetailRecalculateDistanceDialogMessage =>
      'La distance de cette course sera recalculée à partir de sa trace GPS avec le filtre GPS amélioré, qui supprime la distance en trop due aux imprécisions du GPS. La distance enregistrée à l\'origine est conservée et affichée à côté de la nouvelle.';

  @override
  String get runDetailRecalculateDistanceConfirm => 'Recalculer';

  @override
  String get runDetailRecalculatingDistance =>
      'Recalcul en cours — actualisez dans une minute';

  @override
  String runDetailRecalculateDistanceFailed(String error) {
    return 'Impossible de recalculer la distance : $error';
  }

  @override
  String get runDetailRecalculateDistanceNotOwner =>
      'Seule la personne qui a enregistré cette course peut en recalculer la distance.';

  @override
  String get runDetailRecalculateDistanceNoTrack =>
      'Cette course n\'a pas de trace GPS à partir de laquelle recalculer la distance.';

  @override
  String runDetailOriginallyRecorded(String distance) {
    return 'Enregistrée à l\'origine : $distance';
  }

  @override
  String runDetailRouteSaved(String name, int kept, int smoothed) {
    String _temp0 = intl.Intl.pluralLogic(
      kept,
      locale: localeName,
      other: '$kept points',
      one: '$kept point',
    );
    return '« $name » enregistré — $_temp0 ($smoothed lissés)';
  }

  @override
  String runDetailRouteSaveFailed(String name) {
    return 'Impossible d\'enregistrer « $name » comme itinéraire.';
  }

  @override
  String get routeSavedForItsAccount =>
      'Itinéraire enregistré. Connectez-vous au compte avec lequel il a été créé pour le voir.';

  @override
  String get routeNotKeptAccountDeleted =>
      'Itinéraire non enregistré. Le compte avec lequel il a été créé a été supprimé.';

  @override
  String runDetailMakePublicFailed(String error) {
    return 'Impossible de rendre la course publique : $error';
  }

  @override
  String get runDetailShareZonesUnknown =>
      'Impossible de charger vos zones de confidentialité, rien n\'a donc été partagé. Vérifiez votre connexion et réessayez.';

  @override
  String get runDetailMakePublicTitle => 'Rendre cette course publique ?';

  @override
  String get runDetailMakePublicBodyZone =>
      'Le partage rend cette course publique afin que toute personne disposant du lien puisse la consulter. Cette course commence ou se termine dans l\'une de vos zones de confidentialité, les spectateurs verront donc une trace écourtée, les segments situés dans la zone étant masqués.';

  @override
  String get runDetailMakePublicBodyHasZones =>
      'Le partage rend cette course publique afin que toute personne disposant du lien puisse la consulter. Aucune de vos zones de confidentialité ne recoupe cette trace, la trace complète sera donc visible.';

  @override
  String get runDetailMakePublicBodyNoZones =>
      'Le partage rend cette course publique afin que toute personne disposant du lien puisse la consulter — y compris les points de départ et d\'arrivée de votre course. Vous n\'avez aucune zone de confidentialité configurée. Pensez à en ajouter une autour de votre domicile avant de partager.';

  @override
  String get runDetailMakePublic => 'Rendre publique';

  @override
  String get runDetailMakePrivate => 'Rendre privée';

  @override
  String get runDetailMakePrivateTitle => 'Rendre cette course privée ?';

  @override
  String get runDetailMakePrivateBody =>
      'Le lien de partage public et la page des spectateurs en direct cesseront de fonctionner. Toute personne ouvrant un ancien lien ne verra plus cette course.';

  @override
  String runDetailMakePrivateFailed(String error) {
    return 'Impossible de rendre la course privée : $error';
  }

  @override
  String get runDetailMadePrivate => 'La course est désormais privée';

  @override
  String get runDetailMadePublic => 'La course est désormais publique';

  @override
  String get runDetailVisibilityPublic => 'Public';

  @override
  String get runDetailVisibilityPrivate => 'Privé';

  @override
  String get runDetailVisibilityFollowers => 'Abonnés';

  @override
  String get runDetailVisibilityShared => 'Partagé';

  @override
  String get runDetailVisibilityPrivateSemantics =>
      'Privé. Rendre cette course publique';

  @override
  String get runDetailVisibilityPublicSemantics =>
      'Public. Rendre cette course privée';

  @override
  String runDetailVisibilityAudienceSemantics(String level) {
    return '$level. Modifier qui peut voir cette course';
  }

  @override
  String get runDetailDeleteTitle => 'Supprimer la course ?';

  @override
  String get runDetailDeleteBody => 'Cette action est irréversible.';

  @override
  String get runDetailDeleteQueued =>
      'Échec de la suppression dans le cloud ; la course est conservée pour l\'instant — nouvelle tentative une fois en ligne.';

  @override
  String get runDetailDeleting => 'Suppression de la course…';

  @override
  String get runDetailSuggestLink => 'Associer';

  @override
  String get runDetailSuggestDismiss => 'Ignorer';

  @override
  String get runDetailSuggestRanRoute => 'On dirait que vous avez parcouru ';

  @override
  String get runDetailSuggestLinkPrompt =>
      'Associer cette course à cet itinéraire ?';

  @override
  String get runDetailRouteChoiceTitle => 'Quel itinéraire était-ce ?';

  @override
  String get runDetailRouteChoiceBody =>
      'Cette course correspond à plusieurs de vos itinéraires enregistrés. Choisissez celui que vous avez couru.';

  @override
  String get runDetailMatchPending => 'Ajustement aux routes…';

  @override
  String get runDetailMatchSkipped => 'Non ajustée (trop peu de points)';

  @override
  String get runDetailMatchFailed =>
      'Échec de l\'ajustement — trace brute affichée';

  @override
  String get runDetailMatchOffline =>
      'Hors ligne — trace brute affichée, nouvelle tentative à venir';

  @override
  String get runDetailMatchMatched => 'Ajustée';

  @override
  String get runDetailRematchQueueing => 'Mise en file…';

  @override
  String get runDetailRematch => 'Réajuster';

  @override
  String get runDetailSegStatDistance => 'Distance';

  @override
  String get runDetailSegStatTime => 'Temps';

  @override
  String get runDetailSegStatPace => 'Allure';

  @override
  String get runDetailSegStatHr => 'FC';

  @override
  String get runDetailSegStatGain => 'Dénivelé +';

  @override
  String get runDetailSegDismiss => 'Ignorer';

  @override
  String runDetailSegRange(String start, String end, String unit) {
    return '$start–$end $unit';
  }

  @override
  String get publicRunLiveTitle => 'En direct maintenant';

  @override
  String get publicRunLiveSub =>
      'Cette course est toujours en cours. Suivez-la sur le suivi en direct.';

  @override
  String get publicRunWatchLive => 'Suivre en direct';

  @override
  String get publicRunTitle => 'Course';

  @override
  String get publicRunLoadError => 'Impossible de charger cette course.';

  @override
  String get publicRunUnavailable =>
      'Cette course est privée ou n\'est plus disponible.';

  @override
  String get publicRunAuthorFallback => 'Coureur';

  @override
  String get publicRunStatDistance => 'Distance';

  @override
  String get publicRunStatTime => 'Temps';

  @override
  String get publicRunStatPace => 'Allure';

  @override
  String get publicRunSectionSegments => 'Segments';

  @override
  String get routesSyncFailedOffline =>
      'Impossible de synchroniser les itinéraires — hors ligne';

  @override
  String get routesBookmarksLoadFailed =>
      'Impossible de charger vos itinéraires en signets';

  @override
  String get routesLoadMoreFailed =>
      'Impossible de charger plus d\'itinéraires';

  @override
  String routesStarUpdateFailed(String error) {
    return 'Impossible de mettre à jour le favori : $error';
  }

  @override
  String get routesImportFailedLocalOnly =>
      'Échec de l\'import : choisissez le fichier dans le stockage local, pas dans un sélecteur de documents uniquement cloud.';

  @override
  String routesImportNotSaved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count itinéraires n\'ont pas pu être enregistrés',
      one: '1 itinéraire n\'a pas pu être enregistré',
    );
    return '$_temp0';
  }

  @override
  String routesImported(int count, int markers, String name) {
    String _temp0 = intl.Intl.pluralLogic(
      markers,
      locale: localeName,
      other: '« $name » importé avec $markers repères de parcours',
      one: '« $name » importé avec $markers repère de parcours',
      zero: '« $name » importé',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count itinéraires importés',
      one: '$_temp0',
    );
    return '$_temp1';
  }

  @override
  String routesImportFailed(String error) {
    return 'Échec de l\'import : $error';
  }

  @override
  String get routesImportSharedFailed =>
      'Impossible d\'importer ce fichier : ce n\'est pas un itinéraire valide.';

  @override
  String routesSaved(String name) {
    return '« $name » enregistré';
  }

  @override
  String get historySelectionHint =>
      'Appuyez longuement sur une course pour en sélectionner plusieurs';

  @override
  String get routesSelectionHint =>
      'Appuyez longuement sur un itinéraire pour en sélectionner plusieurs';

  @override
  String get routesEmptyTitle => 'Aucun itinéraire pour l\'instant';

  @override
  String get routesEmptyBody =>
      'Touchez Créer pour tracer un itinéraire sur la carte, ou importez un fichier GPX, KML, KMZ, GeoJSON ou TCX.';

  @override
  String get routesEmptyBodyImportOnly =>
      'Touchez Importer pour ajouter un fichier GPX, KML, KMZ, GeoJSON ou TCX.';

  @override
  String get routesBuild => 'Créer';

  @override
  String get routesBuildDescription => 'Tracez un itinéraire sur la carte';

  @override
  String get routesImport => 'Importer';

  @override
  String get routesImportDescription =>
      'Depuis un fichier GPX, KML ou un autre fichier d\'itinéraire';

  @override
  String get routesNoMatch => 'Aucun itinéraire ne correspond à ces filtres';

  @override
  String get routesClearFilters => 'Effacer les filtres';

  @override
  String routesLoadMore(int count) {
    return 'Charger $count de plus';
  }

  @override
  String get routesQueuedToSync => 'En attente de synchronisation';

  @override
  String get routesSavedForOffline => 'Enregistré hors ligne';

  @override
  String get routesUnstarRoute => 'Retirer l\'itinéraire des favoris';

  @override
  String get routesStarForWatch => 'Marquer pour afficher sur la montre';

  @override
  String get routesViewGroup => 'Section itinéraires';

  @override
  String get routesViewMine => 'Les miens';

  @override
  String get routesViewExplore => 'Explorer';

  @override
  String get routesPublicRoutes => 'Itinéraires publics';

  @override
  String get routesSearchHint => 'Rechercher des itinéraires par nom…';

  @override
  String get routesClearSearch => 'Effacer la recherche';

  @override
  String get routesStarred => 'Favoris';

  @override
  String routesCountMeta(int visible, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$visible sur $total itinéraires',
      one: '$visible sur $total itinéraire',
    );
    return '$_temp0';
  }

  @override
  String get routesSurfaceAny => 'Toute surface';

  @override
  String get routesSurfaceRoad => 'Route';

  @override
  String get routesSurfaceTrail => 'Sentier';

  @override
  String get routesSurfaceMixed => 'Mixte';

  @override
  String get routesSortNewest => 'Plus récents d\'abord';

  @override
  String get routesSortLongest => 'Plus long';

  @override
  String get routesSortShortest => 'Plus court';

  @override
  String get routesSortMostRun => 'Les plus parcourus';

  @override
  String get routesSortAlpha => 'A–Z';

  @override
  String routesDeleteConfirmTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Supprimer $count itinéraires ?',
      one: 'Supprimer $count itinéraire ?',
    );
    return '$_temp0';
  }

  @override
  String get routesDeleteConfirmBody => 'Cette action est irréversible.';

  @override
  String routesSelectionTitle(int count) {
    return '$count sélectionné(s)';
  }

  @override
  String routesDeletePartial(int deleted, int failed) {
    return '$deleted supprimé(s) ; $failed échec(s) — vérifiez votre connexion.';
  }

  @override
  String routesDeleteAccountChanged(int deleted, int waiting) {
    return 'Le compte connecté a changé, la suppression s\'est donc arrêtée. Supprimés : $deleted. À supprimer quand le premier compte se reconnectera ici : $waiting.';
  }

  @override
  String routesDeleteDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count itinéraires supprimés.',
      one: '$count itinéraire supprimé.',
    );
    return '$_temp0';
  }

  @override
  String routesDeletePhoneOnly(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count itinéraires retirés de ce téléphone uniquement. Nous ne les avons pas trouvés en ligne, rien n\'y a donc été supprimé.',
      one:
          '$count itinéraire retiré de ce téléphone uniquement. Nous ne l\'avons pas trouvé en ligne, rien n\'y a donc été supprimé.',
    );
    return '$_temp0';
  }

  @override
  String routesUnplacedNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Nous ne savons pas à qui appartiennent $count itinéraires de ce téléphone.',
      one:
          'Nous ne savons pas à qui appartient $count itinéraire de ce téléphone.',
    );
    return '$_temp0';
  }

  @override
  String get routesUnplacedTitle => 'À qui sont ces itinéraires ?';

  @override
  String get routesUnplacedBody =>
      'Nous n\'avons pu associer ces itinéraires à aucun compte en ligne : ce téléphone contient peut-être la seule copie. Rien n\'est envoyé ni supprimé tant que vous n\'avez pas choisi. Un itinéraire que vous gardez est enregistré comme privé dans votre compte.';

  @override
  String get routesUnplacedKeep => 'Garder comme le mien';

  @override
  String get routesUnplacedNotMine => 'Pas à moi';

  @override
  String get routesUnplacedHidden => 'Itinéraire d\'un autre compte';

  @override
  String get routesUnplacedHiddenBody =>
      'Il appartient peut-être à une autre personne qui utilise ce téléphone, son nom est donc masqué. Choisissez « Pas à moi » pour le laisser ici pour elle.';

  @override
  String get routesUnplacedRemoveTitle => 'Retirer cet itinéraire ?';

  @override
  String get routesUnplacedRemoveBody =>
      'Ce téléphone contient peut-être la seule copie. Cette action est irréversible.';

  @override
  String get routeBuilderRouteCleared => 'Itinéraire effacé';

  @override
  String routeBuilderPointsSummary(int count, String distance) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count points, $distance',
      one: '$count point, $distance',
    );
    return '$_temp0';
  }

  @override
  String get routeBuilderRouteFailedStraightLines =>
      'Échec du calcul d\'itinéraire — affichage de lignes droites entre vos points.';

  @override
  String get routeBuilderSnapUnavailable =>
      'L\'accrochage aux routes est indisponible — les points se placent là où vous touchez, reliés par des lignes droites.';

  @override
  String routeBuilderSegmentsFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count segments n\'ont pas pu s\'aligner sur une route. Déplacez les points concernés pour ajuster.',
      one:
          '$count segment n\'a pas pu s\'aligner sur une route. Déplacez le point concerné pour ajuster.',
    );
    return '$_temp0';
  }

  @override
  String get routeBuilderDrawShape => 'Dessiner une forme';

  @override
  String get routeBuilderDrawHint =>
      'Faites glisser sur la carte pour dessiner votre forme';

  @override
  String get routeBuilderDrawTooShort =>
      'Dessinez une forme plus grande : la ligne doit faire au moins 300 m.';

  @override
  String get routeBuilderDrawTooLong =>
      'Ce dessin dépasse 100 km. Zoomez et dessinez une forme plus petite.';

  @override
  String get routeBuilderDrawTooComplex =>
      'Ce dessin est trop détaillé pour un itinéraire. Essayez une forme plus simple.';

  @override
  String get routeBuilderDrawNoRoads =>
      'Une partie de votre dessin n\'a ni route ni chemin à proximité. Placez-le sur des rues ou des chemins et réessayez.';

  @override
  String get routeBuilderDrawUnavailable =>
      'Le calcul d\'itinéraire est indisponible pour le moment : votre dessin n\'a pas pu être ajusté. Réessayez dans un instant.';

  @override
  String routeBuilderDrawPoorMatch(int score) {
    return 'Les routes et chemins d\'ici ne correspondent qu\'à $score % de votre dessin : il n\'est donc pas devenu un itinéraire. Essayez une forme plus grande, ou dessinez le long des rues.';
  }

  @override
  String routeBuilderDrawMatch(int score) {
    return 'Correspondance avec votre dessin : $score %';
  }

  @override
  String get routeBuilderDrawMatchClose => 'Très proche';

  @override
  String get routeBuilderDrawMatchRough => 'Approximative';

  @override
  String get routeBuilderDrawMatchPoor => 'Trop éloigné de votre dessin';

  @override
  String routeBuilderRoutingFailed(String error) {
    return 'Échec du calcul d\'itinéraire : $error';
  }

  @override
  String get routeBuilderTooCloseToPin =>
      'Trop proche d\'un autre point — déplacez un peu plus loin.';

  @override
  String get routeBuilderPinAlreadyThere =>
      'Un point est déjà là — touchez un endroit plus éloigné pour en ajouter un autre.';

  @override
  String routeBuilderWaypoint(int index, int total) {
    return 'Point $index sur $total';
  }

  @override
  String routeBuilderWaypointStart(int index, int total) {
    return 'Point $index sur $total, départ';
  }

  @override
  String routeBuilderWaypointEnd(int index, int total) {
    return 'Point $index sur $total, arrivée';
  }

  @override
  String get routeBuilderTargetTooLong =>
      'Saisissez une distance cible jusqu\'à 1000 km.';

  @override
  String get routeBuilderSaveNeedTwo => 'Placez d\'abord au moins deux points.';

  @override
  String routeBuilderSavedLocally(String detail) {
    return 'Enregistré localement. $detail Sera synchronisé la prochaine fois.';
  }

  @override
  String get routeBuilderServerUnreachable =>
      'Serveur injoignable. Connectez-vous ou vérifiez votre connexion, puis réessayez.';

  @override
  String routeBuilderSaveFailed(String error) {
    return 'Échec de l\'enregistrement : $error';
  }

  @override
  String get routeBuilderSearchHint => 'Rechercher des lieux…';

  @override
  String get routeBuilderGenerateLoop => 'Générer une boucle';

  @override
  String get routeBuilderUndo => 'Annuler';

  @override
  String get routeBuilderClear => 'Effacer';

  @override
  String get routeBuilderClearConfirmTitle => 'Effacer cet itinéraire ?';

  @override
  String get routeBuilderClearConfirmBody =>
      'Tous les points seront supprimés. Cette action est irréversible.';

  @override
  String get routeBuilderSaving => 'Enregistrement…';

  @override
  String get routeBuilderSave => 'Enregistrer';

  @override
  String routeBuilderTapToMovePoint(int number) {
    return 'Touchez pour déplacer le point $number, ou utilisez les icônes';
  }

  @override
  String routeBuilderEmptyHint(String mode) {
    return 'Touchez la carte pour placer des points · $mode';
  }

  @override
  String routeBuilderOnePointHint(String mode) {
    return 'Placez-en un autre pour tracer la ligne · $mode';
  }

  @override
  String routeBuilderStatusGain(String distance, String gain, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count points',
      one: '$count point',
    );
    return '$distance · $gain ↑ · $_temp0';
  }

  @override
  String routeBuilderStatusNoGain(String distance, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count points',
      one: '$count point',
    );
    return '$distance · $_temp0';
  }

  @override
  String routeBuilderDeletePoint(int number) {
    return 'Supprimer le point $number';
  }

  @override
  String get routeBuilderCancelDrag => 'Annuler le déplacement';

  @override
  String get routeBuilderPointList => 'Points du parcours';

  @override
  String routeBuilderPointMovedTo(int from, int to) {
    return 'Point $from déplacé à la position $to';
  }

  @override
  String routeBuilderPointRemoved(int number) {
    return 'Point $number supprimé';
  }

  @override
  String routeBuilderReorderPoint(int number) {
    return 'Réordonner le point $number';
  }

  @override
  String get routeBuilderPointStart => 'Départ';

  @override
  String get routeBuilderPointEnd => 'Arrivée';

  @override
  String get routeBuilderModeTrail => 'Sentier';

  @override
  String get routeBuilderModeRoad => 'Route';

  @override
  String get routeBuilderModeStraight => 'Droite';

  @override
  String get routeBuilderLoopDialogBody =>
      'Distance cible. La boucle part du centre de la carte et y revient.';

  @override
  String get routeBuilderCancel => 'Annuler';

  @override
  String get routeBuilderGenerate => 'Générer';

  @override
  String get routeBuilderSaveDialogTitle => 'Enregistrer l\'itinéraire';

  @override
  String get routeBuilderNameLabel => 'Nom';

  @override
  String get routeBuilderNameHint => 'p. ex. Boucle de la rivière';

  @override
  String get routeBuilderDescriptionLabel => 'Description (facultatif)';

  @override
  String get routeBuilderDescriptionHint =>
      'Surface, dénivelé, stationnement, tout ce qui mérite d\'être noté';

  @override
  String get routeBuilderSaveToLabel => 'Enregistrer dans';

  @override
  String get routeBuilderSaveToPersonal => 'Personnel';

  @override
  String get routeBuilderMakePublic => 'Rendre public';

  @override
  String get routeBuilderMakePublicSubtitle =>
      'Les autres peuvent la trouver dans Découvrir';

  @override
  String get routeDetailStartRun => 'Démarrer la course';

  @override
  String get routeDetailShare => 'Partager';

  @override
  String get routeDetailShareAsImage => 'Partager en image';

  @override
  String get routeDetailShareAsGpx => 'Partager en GPX';

  @override
  String get routeDetailShareAsKml => 'Partager en KML';

  @override
  String get routeDetailShareLink => 'Partager le lien';

  @override
  String get routeDetailSendToWatch => 'Envoyer à la montre';

  @override
  String routeDetailWatchCourseSent(int points) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    return 'Parcours envoyé à la montre ($_temp0)';
  }

  @override
  String routeDetailWatchCourseSentMarkersFailed(int points) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    return 'Parcours envoyé à la montre ($_temp0), mais ses repères n\'ont pas pu être chargés : aucun tableau de marche n\'a été envoyé avec.';
  }

  @override
  String routeDetailWatchCourseSimplified(int source, int points) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    return 'Parcours envoyé à la montre — réduit de $source à $_temp0 pour tenir';
  }

  @override
  String get routeDetailWatchCourseTooShort =>
      'Cet itinéraire a trop peu de points pour être suivi sur la montre';

  @override
  String get routeDetailWatchPushRejected =>
      'La montre a refusé l\'envoi et a conservé ce qu\'elle avait déjà. Réessayez.';

  @override
  String routeDetailWatchCourseFailed(String error) {
    return 'Impossible d\'envoyer le parcours à la montre : $error';
  }

  @override
  String get routeDetailSendToAppleWatch => 'Envoyer à l\'Apple Watch';

  @override
  String routeDetailAppleWatchRouteSent(int points) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    return 'Itinéraire envoyé à l\'Apple Watch ($_temp0)';
  }

  @override
  String routeDetailAppleWatchRouteSimplified(int source, int points) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    return 'Itinéraire envoyé à l\'Apple Watch — réduit de $source à $_temp0 pour tenir';
  }

  @override
  String get routeDetailAppleWatchRouteTooShort =>
      'Cet itinéraire a trop peu de points pour être suivi sur l\'Apple Watch';

  @override
  String routeDetailAppleWatchRouteFailed(String error) {
    return 'Impossible d\'envoyer l\'itinéraire à l\'Apple Watch : $error';
  }

  @override
  String routeDetailWatchCourseAndScheduleSent(int points, int checkpoints) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    String _temp1 = intl.Intl.pluralLogic(
      checkpoints,
      locale: localeName,
      other: '$checkpoints points de contrôle',
      one: '$checkpoints point de contrôle',
    );
    return 'Parcours ($_temp0) et tableau de marche ($_temp1) envoyés à la montre';
  }

  @override
  String routeDetailWatchScheduleThinned(
    int points,
    int source,
    int checkpoints,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    String _temp1 = intl.Intl.pluralLogic(
      checkpoints,
      locale: localeName,
      other: '$checkpoints points de contrôle',
      one: '$checkpoints point de contrôle',
    );
    return 'Parcours ($_temp0) envoyé. Tableau de marche réduit de $source à $_temp1 pour tenir dans la montre';
  }

  @override
  String routeDetailWatchScheduleClockCutoffs(int checkpoints, int unresolved) {
    String _temp0 = intl.Intl.pluralLogic(
      checkpoints,
      locale: localeName,
      other: '$checkpoints points de contrôle',
      one: '$checkpoints point de contrôle',
    );
    String _temp1 = intl.Intl.pluralLogic(
      unresolved,
      locale: localeName,
      other:
          '$unresolved barrières exprimées en heure de la journée nécessitent',
      one: '$unresolved barrière exprimée en heure de la journée nécessite',
    );
    return 'Tableau de marche envoyé ($_temp0), mais $_temp1 une heure de départ — définissez-la sur la feuille d\'assistance pour que la montre les reçoive';
  }

  @override
  String routeDetailWatchScheduleTooManyCutoffs(
    int points,
    int cutoffs,
    int max,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    String _temp1 = intl.Intl.pluralLogic(
      cutoffs,
      locale: localeName,
      other: '$cutoffs barrières horaires',
      one: '$cutoffs barrière horaire',
    );
    return 'Parcours ($_temp0) envoyé, mais le tableau de marche compte $_temp1 et la montre en accepte $max — supprimez-en pour l\'envoyer';
  }

  @override
  String get routeDetailMadePublicForLink =>
      'Rendu public pour que toute personne disposant du lien puisse le voir';

  @override
  String get routeDetailShareConfirmTitle => 'Rendre cet itinéraire public ?';

  @override
  String get routeDetailShareConfirmBody =>
      'Partager un lien rend cet itinéraire public : toute personne disposant du lien peut l\'ouvrir, et il peut apparaître dans Explorer. Vous pouvez le repasser en privé à tout moment.';

  @override
  String get routeDetailShareConfirmCta => 'Rendre public et partager';

  @override
  String routeDetailShareLinkFailed(String error) {
    return 'Impossible de partager le lien : $error';
  }

  @override
  String get routeDetailShareAsGpxMarkers => 'Partager en GPX + repères';

  @override
  String get routeDetailRemoveOfflineSave =>
      'Supprimer l\'enregistrement hors ligne';

  @override
  String get routeDetailSaveForOffline =>
      'Enregistrer pour une utilisation hors ligne';

  @override
  String get routeDetailUnstarRoute => 'Retirer l\'itinéraire des favoris';

  @override
  String get routeDetailStarForWatch => 'Marquer pour afficher sur la montre';

  @override
  String get routeDetailMakePrivate => 'Rendre privé';

  @override
  String get routeDetailMakePublic => 'Rendre public';

  @override
  String get routeDetailRemoveBookmark => 'Retirer le signet';

  @override
  String get routeDetailBookmarkRoute => 'Ajouter aux signets';

  @override
  String get routeDetailReportRoute => 'Signaler l\'itinéraire';

  @override
  String get routeDetailReportReview => 'Signaler l\'avis';

  @override
  String get routeDetailTransferToClub => 'Transférer à un club';

  @override
  String get routeDetailManageClub => 'Détacher ou déplacer vers un autre club';

  @override
  String get routeDetailDeleteRoute => 'Supprimer l\'itinéraire';

  @override
  String get routeDetailStatDistance => 'Distance';

  @override
  String get routeDetailStatOfficialDistance => 'Distance officielle';

  @override
  String get routeDetailStatMeasured => 'Mesurée';

  @override
  String get routeDetailStatElevation => 'Dénivelé';

  @override
  String routeDetailStatReviews(int count) {
    return '$count avis';
  }

  @override
  String get routeDetailPublicRoute => 'Itinéraire public';

  @override
  String get routeDetailPrivateRoute => 'Itinéraire privé';

  @override
  String get routeDetailPublicSubtitle =>
      'Toute personne disposant du lien de partage peut voir cet itinéraire';

  @override
  String get routeDetailPrivateSubtitle =>
      'Vous seul pouvez voir cet itinéraire';

  @override
  String get routeDetailSavedForOffline => 'Enregistré hors ligne';

  @override
  String get routeDetailSaveForOfflineTitle => 'Enregistrer hors ligne';

  @override
  String get routeDetailOfflinePinnedSubtitle =>
      'L\'itinéraire reste sur ce téléphone pour que vous puissiez le parcourir sans connexion.';

  @override
  String get routeDetailOfflineUnpinnedSubtitle =>
      'Conservez cet itinéraire sur votre téléphone pour une utilisation sans réseau.';

  @override
  String get routeDetailDescriptionHeading => 'Description';

  @override
  String get routeDetailDescribe => 'Décrire cet itinéraire';

  @override
  String get routeDetailDescribing => 'Description en cours…';

  @override
  String get routeDetailAiAttribution =>
      'Rédigé par l\'IA à partir des données de l\'itinéraire';

  @override
  String get routeDetailDescribeFailed =>
      'Impossible de générer une description. Veuillez réessayer.';

  @override
  String get routeDetailDescribeConsentRequired =>
      'Les descriptions par IA nécessitent votre consentement à l\'information sur l\'IA mise à jour.';

  @override
  String get routeDetailReviewDisclosure => 'Consulter l\'information';

  @override
  String get routeDetailEnhanceUpgradeHint =>
      'Les descriptions par IA sont une fonctionnalité Pro.';

  @override
  String get routeDetailDescShapeLoop => 'en boucle';

  @override
  String get routeDetailDescShapeOutAndBack => 'aller-retour';

  @override
  String get routeDetailDescShapePointToPoint => 'point à point';

  @override
  String get routeDetailDescSurfaceRoad => 'sur route';

  @override
  String get routeDetailDescSurfaceTrail => 'sur sentier';

  @override
  String get routeDetailDescSurfaceMixed => 'à surface mixte';

  @override
  String get routeDetailDescElevFlat => 'plat';

  @override
  String get routeDetailDescElevRolling => 'légèrement vallonné';

  @override
  String get routeDetailDescElevHilly => 'vallonné';

  @override
  String get routeDetailDescElevMountainous => 'montagneux';

  @override
  String routeDetailDescSentence(
    String name,
    String distance,
    String surface,
    String shape,
  ) {
    return '$name est un itinéraire $shape $surface de $distance.';
  }

  @override
  String routeDetailDescSentenceNoSurface(
    String name,
    String distance,
    String shape,
  ) {
    return '$name est un itinéraire $shape de $distance.';
  }

  @override
  String routeDetailDescClimb(
    String gain,
    String elevation,
    String perKm,
    String unit,
  ) {
    return 'Il présente $gain de dénivelé positif — $elevation, environ $perKm par $unit.';
  }

  @override
  String get routeDetailDescFlat => 'Il présente peu ou pas de dénivelé.';

  @override
  String routeDetailRunCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return '$_temp0';
  }

  @override
  String get routeDetailFeatured => 'En vedette';

  @override
  String get routeDetailSurfaceTrail => 'SENTIER';

  @override
  String get routeDetailSurfaceMixed => 'MIXTE';

  @override
  String get routeDetailSurfaceRoad => 'ROUTE';

  @override
  String get routeDetailAddTagHint => 'ajouter une étiquette';

  @override
  String get routeDetailReviewsHeading => 'Avis';

  @override
  String get routeDetailRate => 'Noter';

  @override
  String routeDetailRateStars(int n) {
    return 'Définir la note à $n sur 5';
  }

  @override
  String get routeDetailReviewsOffline => 'Avis indisponibles hors ligne';

  @override
  String get routeDetailNoReviews => 'Aucun avis pour l\'instant';

  @override
  String get routeDetailRateDialogTitle => 'Noter cet itinéraire';

  @override
  String get routeDetailCommentLabel => 'Commentaire (facultatif)';

  @override
  String get routeDetailCancel => 'Annuler';

  @override
  String get routeDetailSubmit => 'Envoyer';

  @override
  String get routeDetailSignInToReview => 'Connectez-vous pour laisser un avis';

  @override
  String get routeDetailDeleteReview => 'Supprimer votre avis';

  @override
  String routeDetailReviewDeleteFailed(String error) {
    return 'Impossible de supprimer l\'avis : $error';
  }

  @override
  String routeDetailReviewFailed(String error) {
    return 'Échec de l\'envoi de l\'avis : $error';
  }

  @override
  String routeDetailBookmarkFailed(String error) {
    return 'Échec du signet : $error';
  }

  @override
  String get routeDetailPublicWillSync =>
      'Itinéraire défini comme public. Sera synchronisé la prochaine fois.';

  @override
  String get routeDetailPrivateWillSync =>
      'Itinéraire défini comme privé. Sera synchronisé la prochaine fois.';

  @override
  String routeDetailVisibilityFailed(String error) {
    return 'Impossible de mettre à jour la visibilité : $error';
  }

  @override
  String routeDetailStarFailed(String error) {
    return 'Impossible de mettre à jour le favori : $error';
  }

  @override
  String get routeDetailOfflineSaved =>
      'Itinéraire enregistré sur ce téléphone.';

  @override
  String get routeDetailOfflineRemoved =>
      'Retiré des enregistrements hors ligne.';

  @override
  String routeDetailTagSaveFailed(String error) {
    return 'Impossible d\'enregistrer l\'étiquette : $error';
  }

  @override
  String routeDetailTagRemoveFailed(String error) {
    return 'Impossible de supprimer l\'étiquette : $error';
  }

  @override
  String routeDetailShareFailed(String format, String error) {
    return 'Impossible de partager $format : $error';
  }

  @override
  String get routeDetailExportCreditFailed =>
      'Impossible de vérifier les crédits cartographiques de cet itinéraire : rien n\'a été exporté. Réessayez.';

  @override
  String get routeDetailClubsLoadTimeout =>
      'Impossible de charger vos clubs — vérifiez votre réseau.';

  @override
  String get routeDetailClubsLoadFailed => 'Impossible de charger vos clubs.';

  @override
  String get routeDetailDetached =>
      'Détaché du club ; l\'itinéraire est désormais personnel.';

  @override
  String get routeDetailMovedToClub =>
      'Itinéraire déplacé dans la bibliothèque du club.';

  @override
  String routeDetailTransferFailed(String error) {
    return 'Échec du transfert : $error';
  }

  @override
  String get routeDetailDeleteTitle => 'Supprimer l\'itinéraire ?';

  @override
  String get routeDetailDeleteBody => 'Cette action est irréversible.';

  @override
  String get routeDetailDelete => 'Supprimer';

  @override
  String routeDetailDeleteFailed(String error) {
    return 'Échec de la suppression : $error';
  }

  @override
  String get routeDetailDeleteImpactUnknown =>
      'Impossible de vérifier ce qui utilise encore cet itinéraire.';

  @override
  String get routeDetailDeleteNotAllowed =>
      'Seul le propriétaire de l\'itinéraire peut le supprimer.';

  @override
  String get routeDetailDeleteImpactPublic =>
      'Il est public : d\'autres coureurs peuvent le trouver et le suivre.';

  @override
  String routeDetailDeleteImpactRaceListings(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count épreuves du calendrier l\'utilisent comme parcours et perdront leur parcours.',
      one:
          '$count épreuve du calendrier l\'utilise comme parcours et perdra son parcours.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactEvents(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count événements de club l\'utilisent et perdront leur itinéraire.',
      one: '$count événement de club l\'utilise et perdra son itinéraire.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactSaved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count autres coureurs l\'ont enregistré.',
      one: '$count autre coureur l\'a enregistré.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactShares(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count personnes avec qui il est partagé perdront l\'accès.',
      one: '$count personne avec qui il est partagé perdra l\'accès.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactSegments(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count segments créés dessus par d\'autres coureurs seront supprimés.',
      one: '$count segment créé dessus par d\'autres coureurs sera supprimé.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactEfforts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count tentatives d\'autres coureurs sur ses segments seront supprimées.',
      one:
          '$count tentative d\'autres coureurs sur ses segments sera supprimée.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactReviews(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count avis d\'autres coureurs seront supprimés.',
      one: '$count avis d\'un autre coureur sera supprimé.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactConditions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count signalements d\'état d\'autres coureurs seront supprimés.',
      one: '$count signalement d\'état d\'un autre coureur sera supprimé.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactRuns(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses qui l\'ont suivi gardent leurs statistiques mais perdent le lien.',
      one:
          '$count course qui l\'a suivi garde ses statistiques mais perd le lien.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactPhotos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ses $count photos seront supprimées.',
      one: 'Sa $count photo sera supprimée.',
    );
    return '$_temp0';
  }

  @override
  String routeDetailDeleteImpactMarkers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ses $count repères seront supprimés.',
      one: 'Son $count repère sera supprimé.',
    );
    return '$_temp0';
  }

  @override
  String get routeDetailPreview => 'Aperçu';

  @override
  String get routeDirectionReverse => 'Courir en sens inverse';

  @override
  String get routeDirectionOneWay =>
      'Départ à la flèche verte, arrivée au drapeau rouge. Les flèches sur le tracé indiquent le sens.';

  @override
  String get routeDirectionLoop =>
      'Départ et arrivée au drapeau vert. Les flèches sur le tracé indiquent le sens.';

  @override
  String get routeDirectionReversed =>
      'Dans l\'autre sens. L\'itinéraire enregistré ne change pas et la course compte toujours pour cet itinéraire.';

  @override
  String get routeDirectionTimesLeftOut =>
      'Les barrières et objectifs comptés depuis le départ sont omis, car ils valent pour le sens d\'origine de l\'itinéraire.';

  @override
  String routeDirectionReversedName(String name) {
    return '$name (sens inverse)';
  }

  @override
  String get routeDetailPreviewStart => 'Départ';

  @override
  String get routeDetailPreviewFinish => 'Arrivée';

  @override
  String get routeDetailTransferDialogTitle => 'Transférer à un club';

  @override
  String get routeDetailManageClubTitle => 'Gérer l\'appartenance au club';

  @override
  String get routeDetailTransferDialogBody =>
      'Les membres du club verront cet itinéraire dans la bibliothèque du club et pourront l\'ajouter à leurs plans.';

  @override
  String get routeDetailManageClubBody =>
      'Déplacez cet itinéraire vers un autre club que vous administrez, ou détachez-le pour le rendre personnel.';

  @override
  String get routeDetailDetachToPersonal => 'Détacher vers personnel';

  @override
  String get routeDetailDetachSubtitle =>
      'Retire l\'itinéraire de la bibliothèque du club actuel.';

  @override
  String get routeDetailNoAdminClubs =>
      'Vous ne possédez ni n\'administrez encore aucun club.';

  @override
  String get routeDetailCurrentClub => 'Club actuel';

  @override
  String routeDetailClubMemberCount(String location, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count membres',
      one: '$count membre',
    );
    return '$location · $_temp0';
  }

  @override
  String get exploreRoutesTimeout =>
      'Délai de connexion dépassé. Vérifiez votre réseau et réessayez.';

  @override
  String get exploreRoutesSearchFailed =>
      'Échec de la recherche. Touchez Réessayer pour recommencer.';

  @override
  String get exploreRoutesLoadMoreFailed =>
      'Impossible de charger plus — vérifiez votre connexion';

  @override
  String get exploreRoutesNearbyFailed =>
      'Impossible de trouver des itinéraires à proximité. Touchez Réessayer pour recommencer.';

  @override
  String get exploreRoutesEmptyNoMatch =>
      'Aucun itinéraire ne correspond à votre recherche';

  @override
  String get exploreRoutesEmptyFiltered =>
      'Aucun itinéraire ne correspond à ces filtres.';

  @override
  String get exploreRoutesEmptyNearby =>
      'Aucun itinéraire public dans un rayon de 50 km pour l\'instant.';

  @override
  String get exploreRoutesSearchEverywhere => 'Rechercher partout';

  @override
  String get exploreRoutesEmptyNone =>
      'Personne n\'a encore partagé d\'itinéraire.';

  @override
  String get exploreRoutesDistanceAny => 'Toute distance';

  @override
  String get exploreRoutesSurfaceAny => 'Toute surface';

  @override
  String get exploreRoutesSurfaceRoad => 'Route';

  @override
  String get exploreRoutesSurfaceTrail => 'Sentier';

  @override
  String get exploreRoutesSurfaceMixed => 'Mixte';

  @override
  String get exploreRoutesSortNewest => 'Plus récents';

  @override
  String get exploreRoutesSortFeatured => 'En vedette';

  @override
  String get exploreRoutesSort => 'Trier';

  @override
  String exploreRoutesSaved(String name) {
    return '« $name » enregistré dans votre bibliothèque';
  }

  @override
  String get exploreRoutesSaveToLibrary => 'Enregistrer dans la bibliothèque';

  @override
  String get exploreRoutesRemoveFromLibrary => 'Retirer de votre bibliothèque';

  @override
  String exploreRoutesRemoved(String name) {
    return '« $name » retiré de votre bibliothèque';
  }

  @override
  String get exploreRoutesDistanceUnderKm => 'Moins de 5 km';

  @override
  String get exploreRoutesDistanceMidKm => '5–10 km';

  @override
  String get exploreRoutesDistanceLongKm => '10–21 km';

  @override
  String get exploreRoutesDistanceUltraKm => '21 km+';

  @override
  String get exploreRoutesDistanceUnderMi => 'Moins de 3 mi';

  @override
  String get exploreRoutesDistanceMidMi => '3–6 mi';

  @override
  String get exploreRoutesDistanceLongMi => '6–13 mi';

  @override
  String get exploreRoutesDistanceUltraMi => '13 mi+';

  @override
  String heatmapRouteCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count itinéraires',
      one: '$count itinéraire',
    );
    return '$_temp0';
  }

  @override
  String exploreRaceCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return '$_temp0';
  }

  @override
  String get heatmapLocateMe => 'Me localiser';

  @override
  String get heatmapLensShow => 'Afficher';

  @override
  String get exploreLayerHeat => 'Carte de chaleur';

  @override
  String get exploreLayerHeatNote => 'Là où l\'on court le plus';

  @override
  String get exploreHeatSource => 'Chaleur selon';

  @override
  String get exploreHeatPopular => 'Les parcours publics de tous';

  @override
  String get exploreHeatClubsNote =>
      'Les clubs de course publics, à la couleur de la carte de chaleur';

  @override
  String get exploreOpenClub => 'Page du club';

  @override
  String get exploreTagClub => 'Club';

  @override
  String get heatmapLensPopular => 'Populaire';

  @override
  String get heatmapLensOfficial => 'Officiels';

  @override
  String get heatmapLensFriends => 'Amis';

  @override
  String get heatmapLensFeatured => 'En vedette';

  @override
  String get heatmapLensHiddenGems => 'Trésors cachés';

  @override
  String get runHeatmapTitle => 'Où vous avez couru';

  @override
  String get runHeatmapLoading => 'Chargement de vos courses…';

  @override
  String runHeatmapLoadingProgress(int n, int total) {
    return 'Chargement de vos courses… $n/$total';
  }

  @override
  String get runHeatmapEmptyTitle => 'Aucune course cartographiée';

  @override
  String get runHeatmapEmptyBody =>
      'Enregistrez ou importez des courses avec des traces GPS et elles s\'illumineront ici.';

  @override
  String get runHeatmapErrorTitle =>
      'Impossible de charger votre carte de chaleur';

  @override
  String runHeatmapLegendSummary(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n courses cartographiées — plus lumineux là où vous courez le plus.',
      one: '$n course cartographiée — plus lumineux là où vous courez le plus.',
    );
    return '$_temp0';
  }

  @override
  String get publicRouteFallbackTitle => 'Itinéraire';

  @override
  String get publicRouteLoadError => 'Impossible de charger cet itinéraire.';

  @override
  String get publicRouteUnavailable =>
      'Cet itinéraire est privé ou n\'est plus disponible.';

  @override
  String get publicRouteStatDistance => 'Distance';

  @override
  String get publicRouteStatElevation => 'Dénivelé';

  @override
  String get routesLoadErrorRetry =>
      'Impossible de charger vos itinéraires. Vérifiez votre connexion et réessayez.';

  @override
  String get feedTitle => 'Fil';

  @override
  String get feedFindPeople => 'Trouver des gens';

  @override
  String runNotificationPausedTitle(String activity) {
    return '$activity • en pause';
  }

  @override
  String get activityTypeRun => 'Course';

  @override
  String get activityTypeWalk => 'Marche';

  @override
  String get activityTypeHike => 'Trail';

  @override
  String get activityTypeCycle => 'Vélo';

  @override
  String get activityTypeStroller => 'Poussette';

  @override
  String get disciplineBmx => 'BMX';

  @override
  String get disciplineCommute => 'Trajet domicile-travail';

  @override
  String get disciplineCyclocross => 'Cyclo-cross';

  @override
  String get disciplineDownhill => 'Descente';

  @override
  String get disciplineEasyWalk => 'Promenade';

  @override
  String get disciplineEbike => 'Vélo électrique';

  @override
  String get disciplineGravel => 'Gravel';

  @override
  String get disciplineHandcycle => 'Handbike';

  @override
  String get disciplineIndoor => 'En intérieur';

  @override
  String get disciplineMountain => 'VTT';

  @override
  String get disciplineObstacle => 'Course à obstacles';

  @override
  String get disciplineRecumbent => 'Vélo couché';

  @override
  String get disciplineRucking => 'Marche lestée';

  @override
  String get disciplineSpeedWalk => 'Marche rapide';

  @override
  String get disciplineSwimrun => 'Swimrun';

  @override
  String get disciplineTrack => 'Piste';

  @override
  String get disciplineTransition => 'Transition';

  @override
  String get disciplineTreadmill => 'Tapis de course';

  @override
  String get disciplineUltra => 'Ultra';

  @override
  String get disciplineVirtual => 'Virtuel';

  @override
  String get disciplineWheelchair => 'Fauteuil roulant';

  @override
  String get feedActivityAll => 'Tout';

  @override
  String get feedActivityLift => 'Muscu';

  @override
  String get feedLiftSetsLabel => 'Séries';

  @override
  String get feedLiftVolume => 'Volume';

  @override
  String get feedLiftUntitled => 'Séance';

  @override
  String get feedLoadMore => 'Charger plus';

  @override
  String feedLoadMoreFailed(String error) {
    return 'Impossible de charger plus : $error';
  }

  @override
  String get feedLoadError => 'Impossible de charger le fil.';

  @override
  String get feedEveryoneYouFollow => 'Tous ceux que vous suivez';

  @override
  String get feedFilterAuthor => 'Activité de';

  @override
  String get feedRunnerFallback => 'Coureur';

  @override
  String get relativeJustNow => 'À l\'instant';

  @override
  String relativeMinutesAgo(int count) {
    return 'il y a $count min';
  }

  @override
  String relativeHoursAgo(int count) {
    return 'il y a $count h';
  }

  @override
  String get relativeYesterday => 'Hier';

  @override
  String relativeDaysAgo(int count) {
    return 'il y a $count j';
  }

  @override
  String relativeWeeksAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'il y a $count semaines',
      one: 'il y a 1 semaine',
    );
    return '$_temp0';
  }

  @override
  String get coachArchiveToday => 'Aujourd\'hui';

  @override
  String coachArchiveDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'il y a $count jours',
    );
    return '$_temp0';
  }

  @override
  String get feedLast14Days => '14 derniers jours';

  @override
  String get feedEmptyTitle => 'Votre fil est vide';

  @override
  String get feedEmptyBody =>
      'Suivez d\'autres coureurs pour voir leurs courses publiques ici.';

  @override
  String get feedNoMatchesTitle => 'Aucun résultat';

  @override
  String get feedNoMatchesBody =>
      'Rien ne correspond aux filtres actuels sur les 14 derniers jours.';

  @override
  String get feedNoActivityTitle => 'Aucune activité récente';

  @override
  String get feedNoActivityBody =>
      'Personne que vous suivez n\'a enregistré de course publique ces 14 derniers jours.';

  @override
  String get feedClearFilters => 'Effacer les filtres';

  @override
  String feedKudosUpdateFailed(String error) {
    return 'Impossible de mettre à jour les kudos : $error';
  }

  @override
  String get profileTitle => 'Profil';

  @override
  String get profileRunnerFallback => 'Coureur';

  @override
  String get profileTabRuns => 'Courses';

  @override
  String get profileTabFollowers => 'Abonnés';

  @override
  String get profileTabFollowing => 'Abonnements';

  @override
  String get profileTabNotifications => 'Notifications';

  @override
  String get profileReportUser => 'Signaler l\'utilisateur';

  @override
  String get profileUnblock => 'Débloquer ce profil';

  @override
  String get profileBlock => 'Bloquer ce profil';

  @override
  String get profileLoadError => 'Impossible de charger le profil.';

  @override
  String get profileSectionError => 'Impossible de charger cette section.';

  @override
  String get profileNotFound => 'Profil introuvable.';

  @override
  String get profileFollowing => 'Abonné';

  @override
  String get profileFollow => 'Suivre';

  @override
  String get profileRunsEmptySelf =>
      'Vous n\'avez pas encore partagé de course.';

  @override
  String get profileRunsEmptyOther => 'Aucune course publique pour le moment.';

  @override
  String profilePrivateRunsNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count de vos courses ne sont pas publiques, elles n\'apparaissent donc pas ici.',
      one:
          '$count de vos courses n\'est pas publique, elle n\'apparaît donc pas ici.',
    );
    return '$_temp0';
  }

  @override
  String get profilePrivateRunsNoteLink => 'Tout voir dans Courses';

  @override
  String get profileFollowersEmpty => 'Aucun abonné pour le moment.';

  @override
  String get profileFollowingEmpty => 'Vous ne suivez personne.';

  @override
  String profileLoadMore(int count) {
    return 'Charger $count de plus';
  }

  @override
  String get profileLoadMoreFollowersFailed =>
      'Impossible de charger plus d\'abonnés';

  @override
  String get profileLoadMoreFollowingFailed =>
      'Impossible de charger plus d\'abonnements';

  @override
  String profileFollowUpdateFailed(String error) {
    return 'Impossible de mettre à jour l\'abonnement : $error';
  }

  @override
  String profileBlockConfirmTitle(String name) {
    return 'Bloquer $name ?';
  }

  @override
  String get profileBlockConfirmBody =>
      'Cette personne ne pourra plus vous suivre, donner des kudos à vos courses ni les commenter. Tout abonnement existant entre vous dans un sens ou l\'autre sera supprimé. Vous pouvez débloquer depuis cette page à tout moment.';

  @override
  String get profileBlockConfirmAction => 'Bloquer';

  @override
  String get profileCancel => 'Annuler';

  @override
  String get profileThisRunner => 'ce coureur';

  @override
  String get profileRunnerNoun => 'coureur';

  @override
  String profileBlocked(String name) {
    return '$name bloqué';
  }

  @override
  String profileBlockFailed(String error) {
    return 'Échec du blocage : $error';
  }

  @override
  String profileUnblocked(String name) {
    return '$name débloqué';
  }

  @override
  String profileUnblockFailed(String error) {
    return 'Échec du déblocage : $error';
  }

  @override
  String get profileNotifAll => 'Toutes';

  @override
  String get profileNotifUnread => 'Non lues';

  @override
  String get profileMarkAllRead => 'Tout marquer comme lu';

  @override
  String profileMarkAllReadFailed(String error) {
    return 'Échec du marquage comme lu : $error';
  }

  @override
  String get profileNotifsCaughtUp => 'Vous êtes à jour.';

  @override
  String get profileNotifsEmpty => 'Aucune notification pour le moment.';

  @override
  String get profileDismiss => 'Ignorer';

  @override
  String profileDismissFailed(String error) {
    return 'Échec du rejet : $error';
  }

  @override
  String get profileNotifSomeone => 'Quelqu\'un';

  @override
  String get profileNotifYourRun => 'course';

  @override
  String profileNotifNameAndOthers(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count autres',
      one: '$count autre',
    );
    return '$name et $_temp0';
  }

  @override
  String profileNotifAndOthers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'et $count autres',
      one: 'et $count autre',
    );
    return '$_temp0';
  }

  @override
  String get profileNotifShowLess => 'Afficher moins';

  @override
  String profileNotifKudos(String name, String dist) {
    return '$name a donné des kudos à votre $dist';
  }

  @override
  String profileNotifComment(String name, String dist) {
    return '$name a commenté votre $dist';
  }

  @override
  String profileNotifCommentReply(String name) {
    return '$name a répondu à votre commentaire';
  }

  @override
  String profileNotifReaction(String name) {
    return '$name a réagi à votre course';
  }

  @override
  String profileNotifCommentLike(String name) {
    return '$name a aimé votre commentaire';
  }

  @override
  String profileNotifMention(String name) {
    return '$name vous a mentionné dans un commentaire';
  }

  @override
  String profileNotifFollow(String name) {
    return '$name a commencé à vous suivre';
  }

  @override
  String profileNotifEventRsvpTitled(String name, String title) {
    return '$name a confirmé sa présence à votre événement « $title »';
  }

  @override
  String profileNotifEventRsvp(String name) {
    return '$name a confirmé sa présence à votre événement';
  }

  @override
  String profileNotifPlanUpdate(String name) {
    return '$name a mis à jour votre plan d\'entraînement';
  }

  @override
  String profileNotifMessage(String name) {
    return '$name vous a envoyé un message';
  }

  @override
  String profileNotifClubPostNamed(String name, String club) {
    return '$name a publié dans $club';
  }

  @override
  String profileNotifClubPost(String name) {
    return '$name a publié dans un club dont vous êtes membre';
  }

  @override
  String profileNotifRunCompletedDist(String name, String dist) {
    return '$name a terminé une course de $dist';
  }

  @override
  String profileNotifRunCompleted(String name) {
    return '$name a terminé une course';
  }

  @override
  String profileNotifPlanAssigned(String name) {
    return '$name vous a attribué un plan d\'entraînement';
  }

  @override
  String profileNotifPlanAiEdit(String name) {
    return '$name a appliqué des modifications proposées par l\'IA à un plan que vous avez attribué';
  }

  @override
  String profileNotifPlanAdjusted(String name) {
    return 'Un plan que vous avez attribué à $name s\'est ajusté après des séances manquées';
  }

  @override
  String profileNotifPlanAdjustmentReverted(String name) {
    return '$name a choisi de garder la semaine d\'origine d\'un plan que vous avez attribué';
  }

  @override
  String profileNotifPlanChangeRequest(String name) {
    return '$name propose une modification d\'un plan que vous avez attribué';
  }

  @override
  String profileNotifPlanChangeDecision(String name) {
    return '$name a répondu à votre proposition de modification du plan';
  }

  @override
  String get planChangeTitle => 'Modification de plan proposée';

  @override
  String get planChangeWaitingForCoach =>
      'En attente de la réponse de votre coach';

  @override
  String get planChangeWaitingForYou => 'Votre athlète attend votre réponse';

  @override
  String get planChangeApprovedByCoach => 'Acceptée par le coach et appliquée';

  @override
  String get planChangeApprovedInPartByCoach =>
      'Acceptée en partie par le coach ; les lignes affichées ont été appliquées';

  @override
  String get planChangeDeclinedByCoach => 'Refusée par le coach';

  @override
  String get planChangeWithdrawnByAthlete => 'Retirée par l\'athlète';

  @override
  String get planChangeAppliedByAthlete =>
      'Appliquée par l\'athlète sans le coach';

  @override
  String planChangeMinutes(int n) {
    return '$n min';
  }

  @override
  String planChangeIncludeLine(String line) {
    return 'Inclure cette modification : $line';
  }

  @override
  String planChangeWeekLabel(int n) {
    return 'Objectif de la semaine $n';
  }

  @override
  String get planChangeSkipped => 'Ignorée';

  @override
  String planChangeWeekTarget(int n, String from, String to) {
    return 'Objectif de la semaine $n : $from → $to';
  }

  @override
  String get planChangeUnreadable =>
      'Certaines de ces modifications ne peuvent plus être affichées.';

  @override
  String planChangeCoachNote(String note) {
    return 'Note du coach : $note';
  }

  @override
  String get planChangeNoteLabel => 'Note à votre athlète (facultatif)';

  @override
  String get planChangeNotePlaceholder => 'Pourquoi vous acceptez ou refusez';

  @override
  String get planChangeDecline => 'Refuser';

  @override
  String get planChangeApprove => 'Accepter';

  @override
  String get planChangeApproveSelected => 'Accepter la sélection';

  @override
  String get planChangeApplyMyselfHint =>
      'Ce plan vous appartient : vous pouvez appliquer la modification vous-même. Votre coach en sera informé.';

  @override
  String get planChangeWithdraw => 'Retirer';

  @override
  String get planChangeApplyMyself => 'L\'appliquer moi-même';

  @override
  String get planChangeWithdrawConfirmTitle =>
      'Retirer cette modification proposée ?';

  @override
  String get planChangeWithdrawConfirmMessage =>
      'Votre coach n\'aura plus à l\'accepter. Pour la proposer à nouveau, demandez de nouveau au Coach d\'ajuster votre plan.';

  @override
  String get planChangeKeep => 'La garder';

  @override
  String planChangeFailed(String error) {
    return 'Impossible de mettre à jour la modification proposée : $error';
  }

  @override
  String get planChangePlanChangedSince =>
      'Le plan a changé depuis l\'envoi, cette modification ne peut donc pas être appliquée. Il faut la renvoyer.';

  @override
  String get planChangeApprovedToast =>
      'Modification acceptée et appliquée au plan';

  @override
  String get planChangeDeclinedToast => 'Modification refusée';

  @override
  String get planChangeWithdrawnToast => 'Proposition retirée';

  @override
  String get planChangeAppliedToast =>
      'Modification appliquée à votre plan ; votre coach a été informé';

  @override
  String get planChangeLoadFailed =>
      'Impossible de charger les modifications de plan proposées.';

  @override
  String get planChangeRetry => 'Réessayer';

  @override
  String get planChangeWarnTitle =>
      'Avertissements si vous acceptez tout ceci :';

  @override
  String get planChangeWarnTitleRest =>
      'Avertissements si vous acceptez le reste :';

  @override
  String get planChangeWarnLeftOut =>
      'Certains de ces jours sont faits ou passés et ne peuvent plus changer. Décochez-les pour accepter le reste.';

  @override
  String planChangeWarnWeekHigh(String date) {
    return 'La semaine à partir du $date atteindrait au moins 1,5 fois la moyenne des semaines précédentes, au-dessus du niveau que Threkir considère comme sûr.';
  }

  @override
  String planChangeWarnWeekElevated(String date) {
    return 'La semaine à partir du $date serait une forte hausse : 1,3 à 1,5 fois la moyenne des semaines précédentes.';
  }

  @override
  String planChangeWarnRaceWeek(String date) {
    return 'Avec cette épreuve, la semaine à partir du $date serait nettement au-dessus de la moyenne des semaines précédentes.';
  }

  @override
  String planChangeWarnNearRace(String date) {
    return 'Le $date fait partie des jours allégés autour d\'une épreuve, et cette modification y ajoute de la course.';
  }

  @override
  String planChangeWarnHardDays(String first, String second) {
    return 'Deux séances difficiles tomberaient sur des jours consécutifs ($first et $second).';
  }

  @override
  String get planChangeWarnHistoryShort =>
      'Il y a trop peu de courses récentes dans Threkir pour dire si ce volume est sûr.';

  @override
  String get planChangeWarnOther =>
      'Il y a un avertissement que cette version de Threkir ne peut pas afficher.';

  @override
  String get planChangeWarnUnchecked =>
      'Impossible de vérifier la charge d\'entraînement de cette modification, aucun avertissement n\'est donc affiché.';

  @override
  String get profileNotifWorkoutReminder =>
      'Votre séance du jour vous attend dans votre plan';

  @override
  String profileNotifEventCancelTitled(String title) {
    return 'Une occurrence de « $title » a été annulée';
  }

  @override
  String get profileNotifEventCancel =>
      'Une occurrence d\'événement à laquelle vous avez répondu a été annulée';

  @override
  String profileNotifClubJoinRequest(String name) {
    return '$name demande à rejoindre votre club';
  }

  @override
  String profileNotifClubJoinRequestNamed(String name, String club) {
    return '$name demande à rejoindre $club';
  }

  @override
  String get profileNotifClubJoinApproved =>
      'Votre demande d\'adhésion à un club a été acceptée';

  @override
  String profileNotifClubJoinApprovedNamed(String club) {
    return 'C\'est fait — votre demande pour rejoindre $club a été acceptée';
  }

  @override
  String get profileNotifEventUpdated =>
      'Un événement auquel vous participez a été modifié';

  @override
  String profileNotifEventUpdatedTitled(String title) {
    return '« $title » a été modifié — consultez les nouveaux détails';
  }

  @override
  String get profileNotifEventDeleted =>
      'Un événement auquel vous aviez répondu a été annulé';

  @override
  String profileNotifEventDeletedTitled(String title) {
    return '« $title » a été annulé';
  }

  @override
  String profileNotifEventCancelRefundedTitled(String title) {
    return 'Une occurrence de « $title » a été annulée — votre paiement est en cours de remboursement';
  }

  @override
  String get profileNotifEventCancelRefunded =>
      'Une occurrence d\'événement que vous aviez payée a été annulée — votre paiement est en cours de remboursement';

  @override
  String profileNotifWaitlistSlotTitled(String title) {
    return 'Une place s\'est libérée pour « $title » et vous est réservée — payez pour l\'obtenir';
  }

  @override
  String get profileNotifWaitlistSlot =>
      'Une place s\'est libérée pour un événement sur la liste d\'attente duquel vous êtes inscrit, et elle vous est réservée — payez pour l\'obtenir';

  @override
  String profileNotifEventReminderTitled(String title) {
    return '« $title » approche';
  }

  @override
  String get profileNotifEventReminder =>
      'Un événement auquel vous participez approche';

  @override
  String get profileNotifAchievement => 'Vous avez obtenu un nouveau succès';

  @override
  String get profileNotifChallengeComplete => 'Vous avez terminé un défi';

  @override
  String get profileNotifContentHidden =>
      'Une de vos publications a été masquée après un signalement';

  @override
  String get profileNotifEffortOffBoard =>
      'L\'un de vos temps ne figure plus au classement. Ouvrez la sortie pour savoir pourquoi.';

  @override
  String get profileNotifEffortBackOnBoard =>
      'Votre temps figure de nouveau au classement.';

  @override
  String get profileNotifDataExportReady =>
      'Votre export de données est prêt à télécharger. Il est conservé 7 jours';

  @override
  String get profileNotifDataExportFailed =>
      'Votre export de données n\'a pas pu être créé';

  @override
  String get profileNotifDataExportExpired =>
      'Votre export de données a expiré. Demandez-en un autre si vous en avez encore besoin';

  @override
  String profileNotifExportNamedReady(String name) {
    return '$name : votre téléchargement est prêt';
  }

  @override
  String profileNotifExportNamedFailed(String name) {
    return '$name : nous n\'avons pas pu préparer votre téléchargement. Réessayez depuis les réglages';
  }

  @override
  String profileNotifExportNamedExpired(String name) {
    return '$name : votre téléchargement a été supprimé après 7 jours. Demandez-en un nouveau quand vous voulez';
  }

  @override
  String get exportNameGpxZip => 'Export cloud (zip GPX)';

  @override
  String get profileNotifStravaRunRemoved =>
      'Vous avez supprimé une course sur Strava, elle a donc été retirée ici aussi. Elle sera effacée définitivement sous 2 jours, même si vous la restaurez';

  @override
  String get profileNotifPaymentReturned =>
      'Un paiement que vous avez fait pour un événement vous est rendu.';

  @override
  String get profileNotifSafetyContactGone =>
      'Un de vos contacts de sécurité n\'est plus disponible. Vérifiez votre liste';

  @override
  String get profileNotifRefundFailed =>
      'Un remboursement que nous avions lancé n\'a pas pu aboutir. L\'argent est toujours chez nous et nous trouverons un autre moyen de vous le rendre.';

  @override
  String get profileNotifPolicyNotice =>
      'Nous modifions notre politique de confidentialité concernant les assistants IA que vous connectez. Ouvrez cette notification pour lire ce qui change.';

  @override
  String get profileNotifUnknown => 'Vous avez une nouvelle notification';

  @override
  String profileNotifGeneric(String name) {
    return '$name a interagi avec votre activité';
  }

  @override
  String get socialTabFeed => 'Fil';

  @override
  String get socialTabPeople => 'Personnes';

  @override
  String get socialTabClubs => 'Clubs';

  @override
  String get socialTabRoutes => 'Itinéraires';

  @override
  String get socialTabEvents => 'Événements';

  @override
  String get discoverSearchPlaceholder => 'Rechercher cours, clubs…';

  @override
  String get discoverActivityAll => 'Toutes les activités';

  @override
  String get discoverCadenceLabel => 'Fréquence';

  @override
  String get discoverCadenceAny => 'Toute fréquence';

  @override
  String get discoverOneOff => 'Ponctuel';

  @override
  String get discoverWeekly => 'Hebdomadaire';

  @override
  String get discoverBiweekly => 'Toutes les 2 semaines';

  @override
  String get discoverMonthly => 'Mensuel';

  @override
  String get discoverDayLabel => 'Jour';

  @override
  String get discoverDayAny => 'N\'importe quel jour';

  @override
  String get discoverDayMon => 'Lun';

  @override
  String get discoverDayTue => 'Mar';

  @override
  String get discoverDayWed => 'Mer';

  @override
  String get discoverDayThu => 'Jeu';

  @override
  String get discoverDayFri => 'Ven';

  @override
  String get discoverDaySat => 'Sam';

  @override
  String get discoverDaySun => 'Dim';

  @override
  String get discoverTimeLabel => 'Moment de la journée';

  @override
  String get discoverTimeAny => 'N\'importe quand';

  @override
  String get discoverMorning => 'Matin';

  @override
  String get discoverAfternoon => 'Après-midi';

  @override
  String get discoverEvening => 'Soir';

  @override
  String get discoverPriceLabel => 'Prix';

  @override
  String get discoverPriceAny => 'Tout prix';

  @override
  String get discoverFree => 'Gratuit';

  @override
  String get discoverPaid => 'Payant';

  @override
  String get discoverNearLabel => 'À proximité';

  @override
  String get discoverNearMe => 'Près de moi';

  @override
  String get discoverNearAnywhere => 'Partout';

  @override
  String get discoverNearNoMatch => 'Lieu introuvable.';

  @override
  String discoverDistanceAway(String distance) {
    return 'à $distance';
  }

  @override
  String get discoverLoading => 'Recherche…';

  @override
  String get discoverEmpty =>
      'Aucune activité publique ne correspond à ces filtres pour l\'instant.';

  @override
  String get discoverSearchFailed =>
      'Impossible de charger les activités. Vérifiez votre connexion et réessayez.';

  @override
  String get clubsTitle => 'Clubs';

  @override
  String get clubsFindPeople => 'Trouver des gens';

  @override
  String get clubsNewClub => 'Nouveau club';

  @override
  String get clubsNewClubHint =>
      'Créez un club pour les personnes avec qui vous courez';

  @override
  String get clubsTabBrowse => 'Parcourir';

  @override
  String get clubsTabMine => 'Mes clubs';

  @override
  String get clubsViewGroup => 'Section clubs';

  @override
  String get clubsJoinWithCode => 'Rejoindre avec un code d\'invitation';

  @override
  String get clubsSearchHint => 'Rechercher par nom ou lieu';

  @override
  String get clubsAreaSearchLost =>
      'La recherche par région ne fonctionne pas pour le moment. Voici seulement les clubs dont le nom ou le lieu contient votre saisie.';

  @override
  String get clubsSearchMineHint => 'Rechercher dans vos clubs';

  @override
  String get clubsMineNoMatch =>
      'Aucun de vos clubs ne correspond à votre recherche';

  @override
  String get clubsTimeoutError =>
      'Délai de connexion dépassé. Vérifiez votre réseau et réessayez.';

  @override
  String get clubsLoadError =>
      'Impossible de charger les clubs. Touchez Réessayer.';

  @override
  String get clubsBadgePrivate => 'PRIVÉ';

  @override
  String clubsMemberCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count membres',
      one: '$count membre',
    );
    return '$_temp0';
  }

  @override
  String get clubsEmptyBrowseTitle =>
      'Aucun club ne correspond à cette recherche.';

  @override
  String get clubsEmptyMineTitle => 'Vous n\'avez encore rejoint aucun club.';

  @override
  String get clubsMissingClubBody =>
      'Votre club n\'apparaît pas ? Il n\'est peut-être pas encore sur Threkir. Créez sa page et invitez vos membres à le rejoindre.';

  @override
  String get clubsSetUpYourClub => 'Configurer votre club';

  @override
  String get clubsHowToCreateClub => 'Comment créer un club';

  @override
  String get clubsEmptyMineBody => 'Allez dans Parcourir pour en trouver un.';

  @override
  String get clubDetailTabFeed => 'Fil';

  @override
  String get clubDetailTabEvents => 'Événements';

  @override
  String get clubDetailTabMembers => 'Membres';

  @override
  String get clubDetailTabRoutes => 'Itinéraires';

  @override
  String get clubDetailTabTemplates => 'Modèles';

  @override
  String get clubDetailTabPhotos => 'Photos';

  @override
  String get clubDetailReadMore => 'Lire la suite';

  @override
  String get clubDetailReportClub => 'Signaler le club';

  @override
  String get clubDetailReportPost => 'Signaler cette publication';

  @override
  String get clubDetailLoadFailedBody =>
      'Impossible de charger ce club. Il a peut-être été supprimé, ou votre session doit être actualisée. Tirez pour réessayer, ou déconnectez-vous et reconnectez-vous depuis les Réglages.';

  @override
  String get clubDetailTimeoutError =>
      'Délai de connexion dépassé. Vérifiez votre réseau et réessayez.';

  @override
  String get clubDetailRequestSent => 'Demande envoyée aux administrateurs.';

  @override
  String clubDetailLeaveTitle(String club) {
    return 'Quitter $club ?';
  }

  @override
  String get clubDetailCancel => 'Annuler';

  @override
  String get clubDetailLeave => 'Quitter';

  @override
  String clubDetailReplyFailed(String error) {
    return 'Impossible de publier la réponse : $error';
  }

  @override
  String clubDetailNameHint(String handle) {
    return 'Les membres du club vous voient sous le nom $handle.';
  }

  @override
  String get clubDetailNameHintAction => 'Ajoutez votre nom à votre compte.';

  @override
  String get clubRoleOwner => 'Propriétaire';

  @override
  String get clubRoleAdmin => 'Admin';

  @override
  String get clubRoleEventOrganiser => 'Organisateur d\'événements';

  @override
  String get clubRoleRaceDirector => 'Directeur de course';

  @override
  String get clubRoleMember => 'Membre';

  @override
  String get clubDetailMembersEmptyTitle => 'Aucun membre pour l\'instant';

  @override
  String get clubDetailMembersEmptyBody =>
      'Dès que quelqu\'un rejoint, il apparaîtra ici avec son rôle.';

  @override
  String get clubDetailMembersLoadFailed => 'Impossible de charger les membres';

  @override
  String get clubDetailMembersLoadMore => 'Charger plus';

  @override
  String get clubDetailMemberActions => 'Actions sur le membre';

  @override
  String get clubDetailRemoveFromClub => 'Retirer du club';

  @override
  String get clubDetailRemoveMemberTitle => 'Retirer le membre';

  @override
  String clubDetailRemoveMemberBody(String name, String club) {
    return 'Retirer $name de $club ?';
  }

  @override
  String get clubDetailRemoveMemberConfirm => 'Retirer';

  @override
  String clubDetailRoleChangeFailed(String error) {
    return 'Impossible de changer le rôle : $error';
  }

  @override
  String clubDetailRemoveMemberFailed(String error) {
    return 'Impossible de retirer le membre : $error';
  }

  @override
  String get clubDetailRequestPending => 'Demande en attente';

  @override
  String get clubDetailInviteOnly => 'Sur invitation';

  @override
  String get clubDetailRequest => 'Demander';

  @override
  String get clubDetailJoin => 'Rejoindre';

  @override
  String get clubDetailOwner => 'Propriétaire';

  @override
  String get clubDetailNextEvent => 'PROCHAIN ÉVÉNEMENT';

  @override
  String clubDetailGoingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count participants',
      one: '$count participant',
    );
    return '$_temp0';
  }

  @override
  String get clubDetailNoPostsMember =>
      'Aucune publication. Partagez une mise à jour avec les membres.';

  @override
  String get clubDetailNoPosts => 'Aucune mise à jour pour le moment.';

  @override
  String get clubDetailShareUpdateHint => 'Partager une mise à jour…';

  @override
  String get clubDetailPost => 'Publier';

  @override
  String get clubDetailReply => 'Répondre';

  @override
  String clubDetailHideReplies(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Masquer $count réponses',
      one: 'Masquer $count réponse',
    );
    return '$_temp0';
  }

  @override
  String clubDetailShowReplies(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count réponses',
      one: '$count réponse',
    );
    return '$_temp0';
  }

  @override
  String get clubDetailShowRepliesUnknown => 'Afficher les réponses';

  @override
  String get clubDetailRepliesLoadFailed =>
      'Impossible de charger les réponses.';

  @override
  String get clubDetailGoingUnread => 'Impossible de vérifier qui participe.';

  @override
  String get clubDetailCancellationsUnread =>
      'Impossible de vérifier si une date a été annulée.';

  @override
  String clubDetailReplyAuthorLine(String name, String time) {
    return '$name · $time';
  }

  @override
  String get clubDetailWriteReplyHint => 'Écrivez une réponse…';

  @override
  String get clubDetailSend => 'Envoyer';

  @override
  String get clubDetailNoEventsAdmin =>
      'Aucun événement à venir. Touchez Créer pour en ajouter un.';

  @override
  String get clubDetailNoEvents => 'Aucun événement à venir.';

  @override
  String get clubDetailCreateEvent => 'Créer un événement';

  @override
  String get clubDetailGoing => 'Participe';

  @override
  String clubDetailApproveFailed(String error) {
    return 'Échec de l\'approbation : $error';
  }

  @override
  String clubDetailDenyFailed(String error) {
    return 'Échec du refus : $error';
  }

  @override
  String clubDetailPendingRequests(int count) {
    return 'Demandes en attente ($count)';
  }

  @override
  String get clubDetailDeny => 'Refuser';

  @override
  String get clubDetailDenyTitle => 'Refuser la demande d\'adhésion';

  @override
  String get clubDetailDenyMessage =>
      'Refuser cette demande d\'adhésion au club ? La personne ne sera pas ajoutée.';

  @override
  String get clubDetailApprove => 'Approuver';

  @override
  String clubDetailMemberCountLine(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count membres.',
      one: '$count membre.',
    );
    return '$_temp0';
  }

  @override
  String clubDetailRouteSaved(String name) {
    return '« $name » enregistré';
  }

  @override
  String get clubDetailBuildRoute => 'Créer un itinéraire pour ce club';

  @override
  String get clubDetailRoutesEmptyBuild =>
      'Aucun itinéraire pour le moment. Créez le parcours officiel ci-dessus, ou transférez l\'un de vos itinéraires personnels depuis la page de détail.';

  @override
  String get clubDetailRoutesEmptyAdmin =>
      'Aucun itinéraire. Les administrateurs peuvent transférer l\'un de leurs itinéraires personnels depuis la page de détail.';

  @override
  String get clubDetailRoutesEmpty =>
      'Aucun itinéraire partagé avec ce club pour le moment.';

  @override
  String get clubDetailRoutesLoadFailed =>
      'Impossible de charger les itinéraires de ce club. Vérifiez votre connexion et réessayez.';

  @override
  String get clubDetailTemplateAdded => 'Modèle ajouté à vos plans.';

  @override
  String clubDetailAdoptFailed(String error) {
    return 'Échec de l\'adoption : $error';
  }

  @override
  String get clubDetailNoTemplatesAdmin =>
      'Aucun modèle pour le moment. Publiez l\'un de vos plans depuis sa page de détail.';

  @override
  String get clubDetailNoTemplates =>
      'Aucun modèle de plan pour ce club pour le moment.';

  @override
  String get clubDetailTemplatesLoadFailed =>
      'Impossible de charger les modèles de ce club. Vérifiez votre connexion et réessayez.';

  @override
  String get clubDetailAdopt => 'Adopter';

  @override
  String get clubDetailSessionTemplatesTitle => 'Modèles de séance';

  @override
  String get clubDetailSessionAdopted => 'Séance ajoutée à vos plans.';

  @override
  String get clubDetailGymRoutineTemplatesTitle => 'Modèles de routine de gym';

  @override
  String get clubDetailGymRoutineTemplatesHint =>
      'Les membres peuvent adopter une routine de gym du club dans leurs propres routines. Les modifications d\'une copie ne se répercutent pas sur le modèle.';

  @override
  String get clubDetailGymRoutineAdopted =>
      'Routine ajoutée à vos routines de gym.';

  @override
  String clubDetailRoutineExerciseCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n exercices',
      one: '$n exercice',
    );
    return '$_temp0';
  }

  @override
  String get eventNotFound => 'Événement introuvable.';

  @override
  String get eventGone =>
      'Cet événement a été supprimé ou vous ne pouvez plus le voir. Les informations affichées ici sont peut-être obsolètes et ne peuvent plus être modifiées.';

  @override
  String get upcomingEventLoadFailed =>
      'Impossible de charger votre prochain événement.';

  @override
  String get upcomingEventOpenFailed => 'Impossible d\'ouvrir cet événement.';

  @override
  String get eventLoadError =>
      'Impossible de charger cet événement. Touchez Réessayer.';

  @override
  String get eventDateLoadError => 'Impossible de charger cette date.';

  @override
  String get eventTimeoutError =>
      'Délai de connexion dépassé. Vérifiez votre réseau et réessayez.';

  @override
  String eventDurationMin(int minutes) {
    return '· $minutes min';
  }

  @override
  String eventGetDirectionsTo(String label) {
    return 'Itinéraire vers $label';
  }

  @override
  String get eventGetDirections => 'Comment s\'y rendre';

  @override
  String get eventCouldNotOpenMaps => 'Impossible d\'ouvrir la carte.';

  @override
  String get eventPickOccurrence => 'CHOISIR UNE OCCURRENCE';

  @override
  String get eventTargetPace => 'Allure cible';

  @override
  String get eventClassSessionEyebrow => 'COURS';

  @override
  String get eventResultSubmitted => 'Résultat soumis.';

  @override
  String eventSubmitFailed(String error) {
    return 'Échec de l\'envoi : $error';
  }

  @override
  String eventRaceControlFailed(String error) {
    return 'Échec du contrôle de course : $error';
  }

  @override
  String eventAttendees(int count) {
    return 'PARTICIPANTS ($count)';
  }

  @override
  String eventPhotosTitle(int count) {
    return 'Photos ($count)';
  }

  @override
  String get eventAddPhoto => 'Ajouter une photo';

  @override
  String get eventPhotoUploading => 'Envoi…';

  @override
  String get eventNoPhotosYet => 'Pas encore de photos.';

  @override
  String get eventNoPhotosAddHint => 'Soyez le premier à en ajouter une.';

  @override
  String get eventWhichRunPhoto => 'De quelle course vient cette photo ?';

  @override
  String get eventNoRecentRuns =>
      'Aucune course récente trouvée. Enregistrez d\'abord une course, puis revenez.';

  @override
  String get eventAddOccurrencePhoto => 'Ajouter une photo de l\'événement';

  @override
  String get eventAddPhotoFromRun => 'Ajouter depuis ma course';

  @override
  String get eventNoRunsInPhotoWindow =>
      'Aucune de vos courses n\'a commencé pendant cet événement. Les photos se rattachent à une course commencée jusqu\'à 2 heures avant et dans les 24 heures après le départ.';

  @override
  String eventPhotoRunsLoadFailed(String error) {
    return 'Impossible de charger vos courses : $error';
  }

  @override
  String get eventPhotosLoadFailed => 'Impossible de charger les photos.';

  @override
  String get eventPhotosRetry => 'Recharger les photos';

  @override
  String get eventPhotoHiddenBadge => 'Masquée';

  @override
  String get eventPhotoHide => 'Masquer';

  @override
  String eventPhotoHideLabel(String name) {
    return 'Masquer la photo de $name';
  }

  @override
  String get eventPhotoRestore => 'Rétablir';

  @override
  String get eventPhotoDelete => 'Supprimer';

  @override
  String get eventPhotoHidden => 'Photo masquée de l\'événement';

  @override
  String eventPhotoModerateFailed(String error) {
    return 'Impossible de mettre à jour la photo : $error';
  }

  @override
  String get eventPhotoDeleted => 'Photo supprimée';

  @override
  String eventPhotoDeleteFailed(String error) {
    return 'Impossible de supprimer la photo : $error';
  }

  @override
  String get eventPhotoRunnerFallback => 'Un coureur';

  @override
  String get eventPhotoUploadFailed => 'Impossible d\'envoyer la photo.';

  @override
  String get eventNoRsvps =>
      'Aucune réponse pour le moment — soyez le premier.';

  @override
  String eventAttendeeStatus(String status) {
    return '($status)';
  }

  @override
  String get eventMarkAttended => 'Marquer comme présent';

  @override
  String get eventMarkNoShow => 'Marquer comme absent';

  @override
  String get eventAttendanceAttended => 'Présent';

  @override
  String get eventAttendanceNoShow => 'Absent';

  @override
  String get eventWriteNoAnswer =>
      'Pas de réponse à temps. L\'opération a peut-être abouti : la page vérifie.';

  @override
  String get eventPaymentCheckFailed =>
      'Impossible de vérifier si un de vos paiements a été remboursé.';

  @override
  String get eventAttendanceFailed =>
      'Impossible de mettre à jour la présence. Veuillez réessayer.';

  @override
  String eventRsvpFailed(String error) {
    return 'Impossible de mettre à jour votre réponse : $error';
  }

  @override
  String get eventRsvpGoing => 'Je participe';

  @override
  String get eventRsvpMaybe => 'Peut-être';

  @override
  String get eventOccurrenceCancelled => 'Cette occurrence a été annulée.';

  @override
  String get eventOccurrenceMoved =>
      'Cette date n\'est plus au programme, votre réponse n\'a donc pas été enregistrée. Vérifiez la date actuelle et répondez à nouveau.';

  @override
  String get eventRsvpWaitlisted => 'En liste d\'attente';

  @override
  String get eventRsvpDeclined => 'Je ne peux pas';

  @override
  String get eventGiveUpPlaceTitle => 'Renoncer à votre place ?';

  @override
  String get eventGiveUpPlaceBody =>
      'Vous ne participerez plus et votre place sera libérée pour une personne de la liste d\'attente. L\'événement est désormais payant : pour revenir plus tard, il faudra payer une place.';

  @override
  String get eventGiveUpPlaceConfirm => 'Renoncer à ma place';

  @override
  String get eventPaidCancelOnWeb =>
      'Votre place à cet événement est liée à un paiement. Annulez-la sur le web, où un éventuel remboursement est traité.';

  @override
  String get eventPaidCancelOnWebOpen => 'Ouvrir l\'événement';

  @override
  String get eventRaceArmed => 'Armée — en attente du GO';

  @override
  String get eventRaceRunning => 'En cours — en direct';

  @override
  String get eventRaceFinished => 'Terminé';

  @override
  String get eventRaceCancelled => 'Annulé';

  @override
  String get eventRaceNotArmed => 'Non armée';

  @override
  String get eventRaceControlLabel => 'CONTRÔLE DE COURSE';

  @override
  String get eventRaceAutoApprove =>
      'Approuver automatiquement les temps soumis';

  @override
  String get eventRaceArm => 'Armer la course';

  @override
  String get eventRaceArmedHint =>
      'Touchez GO quand la course commence. Les montres des participants affichent maintenant la bannière « COURSE ARMÉE ».';

  @override
  String get eventRaceFireGo => 'GO';

  @override
  String get eventRaceCancel => 'Annuler';

  @override
  String eventRaceStartedAt(String time) {
    return 'Démarrée à $time';
  }

  @override
  String get eventRaceEnd => 'Terminer la course';

  @override
  String get eventRaceCancelRace => 'Annuler la course';

  @override
  String get eventRaceEndConfirmBody =>
      'Terminer la course ? Cela finalise l\'événement pour tous les coureurs et est irréversible.';

  @override
  String get eventRaceCancelConfirmBody =>
      'Annuler la course ? Cela interrompt l\'événement pour tous les coureurs.';

  @override
  String get eventUpdatePosted => 'Mise à jour publiée dans le fil du club.';

  @override
  String eventPostUpdateFailed(String error) {
    return 'Impossible de publier la mise à jour : $error';
  }

  @override
  String get eventPostUpdateLabel => 'PUBLIER UNE MISE À JOUR';

  @override
  String get eventUpdateHint =>
      'Décision météo ? Rendez-vous à un autre endroit ?';

  @override
  String get eventPostUpdate => 'Publier la mise à jour';

  @override
  String get eventResultsTitle => 'Résultats';

  @override
  String get eventRemoveMine => 'Supprimer le mien';

  @override
  String get eventRemoveResultTitle => 'Supprimer votre résultat ?';

  @override
  String get eventRemoveResultBody =>
      'Votre temps d\'arrivée soumis sera retiré du classement de cet événement. Vous pourrez le soumettre à nouveau plus tard.';

  @override
  String get eventRemoveResultConfirm => 'Supprimer le résultat';

  @override
  String eventRemoveResultFailed(String error) {
    return 'Impossible de supprimer votre résultat : $error';
  }

  @override
  String get eventSubmitMyTime => 'Soumettre mon temps';

  @override
  String get eventSubmitting => 'Envoi…';

  @override
  String get eventNoResults =>
      'Pas encore de résultats. Soumettez votre temps après l\'événement et les autres le verront ici.';

  @override
  String get eventResultsLoadFailed => 'Impossible de charger les résultats.';

  @override
  String get eventResultsCheckEnded =>
      'Cette page ne recherche plus de nouveaux résultats. La liste est peut-être obsolète.';

  @override
  String eventResultsSearchFound(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n coureurs trouvés',
      one: '$n coureur trouvé',
    );
    return '$_temp0';
  }

  @override
  String get eventResultRunner => 'Coureur';

  @override
  String get eventResultYou => '(vous)';

  @override
  String get eventSubmitTimeTitle => 'Soumettez votre temps';

  @override
  String get eventSubmitTimeSubtitle =>
      'Choisissez une course à associer, ou enregistrez un DNF / DNS.';

  @override
  String get eventRecordDnf => 'Enregistrer un DNF';

  @override
  String get eventRecordDns => 'Enregistrer un DNS';

  @override
  String get eventSubmitCancel => 'Annuler';

  @override
  String get liveSpectatorTitle => 'Suivi en direct';

  @override
  String get liveSpectatorConnectError => 'Connexion impossible.';

  @override
  String get liveSpectatorWaitingGps =>
      'En attente du GPS du coureur : sa position apparaîtra dès que son téléphone captera un signal';

  @override
  String get liveSpectatorBadgeLive => 'En direct';

  @override
  String get liveSpectatorBadgeWaitingGps => 'En attente du GPS';

  @override
  String get liveSpectatorBadgeConnecting => 'Connexion';

  @override
  String get liveSpectatorBadgeStale => 'Retardé';

  @override
  String get liveSpectatorBadgeSignalLost => 'Signal perdu';

  @override
  String get liveSpectatorBadgeNoPosition => 'Aucune position';

  @override
  String get liveSpectatorBadgeSharingEnded => 'Partage terminé';

  @override
  String get liveSpectatorSignalLostTitle => 'Signal perdu';

  @override
  String liveSpectatorLastPositionAt(String time) {
    return 'Dernière position : $time';
  }

  @override
  String get liveSpectatorSignalLostBody =>
      'Rien de plus récent n\'est arrivé depuis. Le téléphone est peut-être hors réseau, en pause ou déchargé. Cet écran ne peut pas savoir si la course est toujours en cours ; il se met à jour de lui-même si une nouvelle position arrive.';

  @override
  String get liveSpectatorNoPositionTitle => 'Aucune position à afficher';

  @override
  String liveSpectatorSharingSince(String time) {
    return 'Début du partage : $time';
  }

  @override
  String get liveSpectatorNoPositionBody =>
      'Cet écran n\'a aucune position du téléphone du coureur. Les positions sont supprimées au bout de 48 heures : une plus ancienne a pu disparaître. Cet écran ne peut pas savoir si la course est toujours en cours ; il se met à jour de lui-même si une nouvelle position arrive.';

  @override
  String get liveSpectatorSharingEndedTitle =>
      'Le partage en direct est terminé';

  @override
  String get liveSpectatorSharingEndedBody =>
      'Le coureur a arrêté le partage, ou la course n\'est plus publique. Cela ne veut pas dire que la course est terminée.';

  @override
  String get liveSpectatorQuietUnchecked =>
      'Cet écran n\'a pas pu chercher une position plus récente à l\'instant : il y en a peut-être une. Il continue d\'essayer.';

  @override
  String get liveSpectatorBadgeApproximate => 'Approximatif';

  @override
  String get liveSpectatorApproximateSub =>
      'Vu pour la dernière fois près d\'ici — approximatif';

  @override
  String get liveSpectatorWeakGpsSub =>
      'Approximatif — le signal GPS du coureur est faible';

  @override
  String get liveSpectatorBadgeFinished => 'Terminé';

  @override
  String get liveSpectatorBadgeDnf => 'DNF';

  @override
  String get liveSpectatorStatRaceTime => 'Temps de course';

  @override
  String get liveSpectatorStatTimer => 'Chrono';

  @override
  String get liveSpectatorStatTimerStale => 'Chrono, dernier point';

  @override
  String get liveSpectatorRecentPace => 'Récente';

  @override
  String liveSpectatorCourseProgress(int p) {
    return '$p % du parcours';
  }

  @override
  String liveSpectatorMotionStopped(int n) {
    return 'Aucun mouvement — $n min au même endroit';
  }

  @override
  String liveSpectatorMotionStoppedAtLeast(int n) {
    return 'Aucun mouvement — au moins $n min au même endroit';
  }

  @override
  String get liveSpectatorConcludedTitle => 'Course terminée';

  @override
  String get liveSpectatorConcludedBody =>
      'Voir le parcours complet, les splits et les statistiques.';

  @override
  String get liveSpectatorViewFullRun => 'Voir la course complète';

  @override
  String get liveUpdatedNow => 'Mis à jour à l\'instant';

  @override
  String liveUpdatedSeconds(int n) {
    return 'Mis à jour il y a ${n}s';
  }

  @override
  String liveUpdatedMinutes(int n) {
    return 'Mis à jour il y a $n min';
  }

  @override
  String liveUpdatedHours(int n) {
    return 'Mis à jour il y a $n h';
  }

  @override
  String liveUpdatedDays(int n) {
    return 'Mis à jour il y a $n j';
  }

  @override
  String get liveCutoffTitle => 'Prochaine barrière horaire';

  @override
  String liveCutoffToGo(String distance) {
    return 'Encore $distance';
  }

  @override
  String liveCutoffEta(String eta) {
    return 'Arrivée prévue $eta';
  }

  @override
  String liveCutoffAhead(String margin) {
    return '$margin de marge';
  }

  @override
  String liveCutoffBehind(String margin) {
    return '$margin de retard';
  }

  @override
  String get liveCutoffWaitingSignal =>
      'En attente d\'un signal récent pour estimer l\'arrivée';

  @override
  String get liveCutoffSignalLost =>
      'Signal perdu — arrivée impossible à estimer';

  @override
  String get liveCutoffOffRoute => 'Pas d\'estimation hors du parcours';

  @override
  String liveOffRoute(String distance) {
    return 'Hors du parcours, à environ $distance';
  }

  @override
  String get liveCutoffExpired => 'L\'heure de la barrière est dépassée';

  @override
  String liveCutoffRequiredPace(String pace) {
    return 'Il faut $pace à partir d\'ici';
  }

  @override
  String liveCutoffRequiredPaceStale(String pace) {
    return 'Il faut $pace depuis le dernier point';
  }

  @override
  String get plansTitle => 'Plans d\'entraînement';

  @override
  String get plansNewPlan => 'Nouveau plan';

  @override
  String get plansNewPlanDescription =>
      'Un entraînement pour une épreuve ou un objectif';

  @override
  String plansDeleteTitle(String name) {
    return 'Supprimer « $name » ?';
  }

  @override
  String get plansDeleteBody =>
      'Toutes les semaines et séances seront supprimées.';

  @override
  String get plansCancel => 'Annuler';

  @override
  String get plansDelete => 'Supprimer';

  @override
  String get plansAbandon => 'Abandonner';

  @override
  String plansAbandonTitle(String name) {
    return 'Abandonner « $name » ?';
  }

  @override
  String get plansAbandonBody =>
      'Ses semaines, ses séances et les courses associées sont conservées. Vous pourrez créer un nouveau plan ensuite.';

  @override
  String plansActionFailed(String error) {
    return 'Impossible de mettre à jour le plan : $error';
  }

  @override
  String get plansStatusUpcoming => 'à venir';

  @override
  String get plansEmptyTitle => 'Aucun plan pour l\'instant.';

  @override
  String get plansEmptyBody =>
      'Choisissez une épreuve objectif et nous planifierons les semaines pour vous.';

  @override
  String get plansTimeoutError =>
      'Délai de connexion dépassé. Vérifiez votre réseau et réessayez.';

  @override
  String get plansLoadError =>
      'Impossible de charger les plans d\'entraînement. Touchez Réessayer.';

  @override
  String get plansStatusActive => 'actif';

  @override
  String get plansStatusPaused => 'en pause';

  @override
  String get plansStatusCompleted => 'terminé';

  @override
  String get plansStatusAbandoned => 'abandonné';

  @override
  String get plansFilterGroupLabel => 'Filtrer les plans par statut';

  @override
  String plansCountMeta(int visible, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$visible sur $total plans',
      one: '$visible sur $total plan',
    );
    return '$_temp0';
  }

  @override
  String get plansFilterAll => 'Tous';

  @override
  String get plansFilterActive => 'Actifs';

  @override
  String get plansFilterPaused => 'En pause';

  @override
  String get plansFilterCompleted => 'Terminés';

  @override
  String get plansFilterAbandoned => 'Abandonnés';

  @override
  String plansNoFilteredPlans(String status) {
    return 'Aucun plan $status.';
  }

  @override
  String get plansShowAllPlans => 'Afficher tous les plans';

  @override
  String get plansHeroGoal => 'Objectif';

  @override
  String get plansHeroTarget => 'Cible';

  @override
  String get plansGoalFinish => 'Terminer';

  @override
  String get plansEventHalf => 'Semi-marathon';

  @override
  String get plansEventFull => 'Marathon';

  @override
  String get plansEventCustom => 'Personnalisé';

  @override
  String plansWeekOf(int week, int total) {
    return 'Semaine $week sur $total';
  }

  @override
  String get plansEnded => 'Terminé';

  @override
  String get plansProgressLabel => 'Progression du plan';

  @override
  String plansMetaWeeks(int weeks, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other: '$weeks semaines',
      one: '$weeks semaine',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours/semaine',
      one: '$days jour/semaine',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String get planNewTitle => 'Nouveau plan';

  @override
  String get planNewNameLabel => 'Nom du plan';

  @override
  String get planNewNameHint => 'ex. Semi-marathon d\'automne';

  @override
  String planNewDefaultName(String goal) {
    return 'Plan $goal';
  }

  @override
  String planNewDefaultNameBeginner(String goal) {
    return 'Marche-course vers $goal';
  }

  @override
  String get planNewGoalRace => 'Épreuve objectif';

  @override
  String get planNewUltraOther => 'Autre distance d\'ultra';

  @override
  String planNewUltraDistance(String unit) {
    return 'Distance de l\'épreuve ($unit)';
  }

  @override
  String get planNewUltraDistanceHint =>
      'Les parcours d\'ultra varient — le Comrades fait de 86 à 90 km selon l\'année. Saisissez la distance exacte de votre épreuve. Les sorties longues se règlent sur le temps de course, pas sur l\'allure.';

  @override
  String get planNewUltraDistanceTooShort =>
      'Un ultra est plus long qu\'un marathon. Choisissez Marathon ou saisissez une distance plus longue.';

  @override
  String get planNewStartDate => 'Date de début';

  @override
  String get planNewDaysPerWeek => 'Jours par semaine';

  @override
  String planNewDaysOption(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count jours',
      one: '$count jour',
    );
    return '$_temp0';
  }

  @override
  String get planNewGoalTimeSection => 'Temps objectif · facultatif';

  @override
  String get planNewBeginnerTitle =>
      'Débutant ? Utilisez un plan marche-course';

  @override
  String get planNewBeginnerSubtitle =>
      'Un programme doux de type C25K avec des intervalles course/marche chronométrés menant à une course continue. Remplace l\'allure du temps objectif.';

  @override
  String get planNewRecent5kSection => 'Temps récent sur 5 km · facultatif';

  @override
  String get planNewRecent5kHelp =>
      'Calez les allures sur un résultat réel plutôt que sur l\'objectif, grâce à l\'équivalence de Riegel qui projette ce résultat sur la distance objectif.';

  @override
  String get planNewRecent5kConfirm =>
      'C\'est un temps que je pourrais réaliser aujourd\'hui — il reflète ma forme actuelle.';

  @override
  String get planNewRecent5kWarning =>
      'Tant que vous ne confirmez pas, les allures sont calculées à partir de votre temps objectif, ou d\'une valeur prudente par défaut si vous le laissez vide. Un ancien résultat peut donner des allures trop rapides à un coureur qui reprend, tout comme un objectif ambitieux.';

  @override
  String planNewOverrideLabel(int count) {
    return 'Remplacer les semaines (par défaut : $count)';
  }

  @override
  String planNewRaceAnchored(int weeks) {
    return 'Calibré sur votre épreuve : un plan de $weeks semaines dont la dernière semaine est celle de l\'épreuve. Ajustez ce que vous voulez avant de le créer.';
  }

  @override
  String planNewRaceChained(String date) {
    return 'Commence le $date, après votre plan actuel et ses jours de récupération.';
  }

  @override
  String get planNewRacePast =>
      'Cette épreuve a déjà eu lieu, les dates ci-dessous sont donc celles par défaut.';

  @override
  String get planNewRaceTooSoon =>
      'Cette épreuve est trop proche pour bâtir un plan complet, les dates ci-dessous sont donc celles par défaut.';

  @override
  String get planNewRaceUnreadable =>
      'Nous n\'avons pas pu lire la date de cette épreuve, les dates ci-dessous sont donc celles par défaut.';

  @override
  String get planNewAiTitle => 'Décrivez le plan que vous voulez';

  @override
  String get planNewAiHint =>
      'Écrivez-le simplement et le formulaire ci-dessous se remplit pour vous. C\'est toujours le générateur de l\'application qui construit le plan — vérifiez chaque champ avant de le créer.';

  @override
  String get planNewAiPlaceholder =>
      'ex. Un semi-marathon en moins de 2 h le 14 mars. Je peux m\'entraîner 4 jours par semaine et mon dernier 5 km était en 26:30.';

  @override
  String get planNewAiButton => 'Remplir le formulaire';

  @override
  String get planNewAiWorking => 'Lecture…';

  @override
  String get planNewAiAppliedTitle =>
      'Rempli à partir de votre description — vérifiez chaque champ.';

  @override
  String get planNewAiAppliedGenerator =>
      'Le plan est construit à partir de ces champs par le générateur de l\'application, pas par l\'IA.';

  @override
  String get planNewAiAppliedRecent5k =>
      'Votre temps sur 5 km a été ajouté mais pas confirmé. Cochez la case seulement s\'il reflète votre forme actuelle.';

  @override
  String planNewAiRaceApplied(String date) {
    return 'Date de début et durée du plan réglées pour que la semaine de l\'épreuve inclue le $date.';
  }

  @override
  String get planNewAiRacePast =>
      'Cette date d\'épreuve est déjà passée, la date de début n\'a donc pas été modifiée.';

  @override
  String get planNewAiRaceTooSoon =>
      'Le jour J est dans moins de quatre semaines, la date de début n\'a donc pas été modifiée — un plan nécessite au moins quatre semaines.';

  @override
  String get planNewAiRaceInvalid =>
      'Cette date d\'épreuve n\'a pas pu être lue, la date de début n\'a donc pas été modifiée.';

  @override
  String get planNewAiAssumptionGoalEventDefault =>
      'Aucune distance d\'épreuve n\'a été mentionnée, l\'objectif est donc un semi-marathon.';

  @override
  String get planNewAiAssumptionDaysDefault =>
      'Aucun nombre de jours d\'entraînement n\'a été mentionné, il est donc réglé sur 4 jours par semaine.';

  @override
  String get planNewAiAssumptionDaysClamped =>
      'Les jours d\'entraînement ont été ramenés à la valeur la plus proche prise en charge (3 à 7 par semaine).';

  @override
  String get planNewAiAssumptionWeeksClamped =>
      'La durée du plan a été ramenée à la valeur la plus proche prise en charge (4 à 24 semaines).';

  @override
  String get planNewAiAssumptionRaceDateDropped =>
      'La date de l\'épreuve n\'a pas pu être utilisée — elle doit être future et à moins de deux ans.';

  @override
  String get planNewAiAssumptionGoalTimeDropped =>
      'Le temps visé semblait irréaliste pour cette distance, il a donc été laissé vide.';

  @override
  String get planNewAiAssumptionRecent5kDropped =>
      'Le temps sur 5 km semblait irréaliste, il a donc été laissé vide.';

  @override
  String get planNewAiAssumptionBeginner5k =>
      'Un plan marche-course pour débutants mène au 5 km, l\'objectif a donc été fixé à 5 km sans temps visé.';

  @override
  String get planNewSeasonAssumptionRaceDroppedInvalid =>
      'Une épreuve illisible a été laissée de côté.';

  @override
  String get planNewSeasonAssumptionRaceDroppedDate =>
      'Une épreuve a été laissée de côté car sa date n\'a pas pu être utilisée — elle doit être future et à moins de deux ans.';

  @override
  String get planNewSeasonAssumptionRaceDroppedDistance =>
      'Une épreuve a été laissée de côté car sa distance sort de ce que le planificateur prend en charge (5 km à 400 km).';

  @override
  String get planNewSeasonAssumptionRaceDateNextYear =>
      'Une date donnée sans année était déjà passée cette année, elle a donc été reportée à l\'année prochaine.';

  @override
  String get planNewSeasonAssumptionGoalTimeDropped =>
      'Un temps visé semblait irréaliste pour sa distance, cette épreuve n\'a donc pas de temps visé.';

  @override
  String get planNewSeasonAssumptionRaceDuplicateMerged =>
      'Une épreuve mentionnée deux fois n\'apparaît qu\'une fois.';

  @override
  String get planNewSeasonAssumptionRacesCapped =>
      'Seules les 12 premières épreuves sont listées — une saison en compte 12 au maximum.';

  @override
  String get planNewSeasonAssumptionPriorityDefault =>
      'Les épreuves sans priorité ont été mises en B.';

  @override
  String get planNewSeasonAssumptionPriorityAAssigned =>
      'Aucune épreuve n\'était marquée comme épreuve A, c\'est donc la plus longue.';

  @override
  String get planNewAiErrorConsent =>
      'L\'assistant de plan nécessite l\'information sur l\'IA mise à jour.';

  @override
  String get planNewAiReviewDisclosure => 'Consulter l\'information';

  @override
  String get planNewAiErrorDailyLimit =>
      'Vous avez utilisé vos requêtes IA du jour. Remplissez le formulaire vous-même ou réessayez demain.';

  @override
  String get planNewAiErrorFallback =>
      'Impossible de lire cela — remplissez le formulaire vous-même.';

  @override
  String get planNewCancel => 'Annuler';

  @override
  String get planNewCreate => 'Créer le plan';

  @override
  String get planNewCreating => 'Création…';

  @override
  String get planNewPreviewTitle => 'Aperçu';

  @override
  String get planNewPaceEasy => 'Facile';

  @override
  String get planNewPaceMarathon => 'Marathon';

  @override
  String get planNewPaceTempo => 'Tempo';

  @override
  String get planNewPaceInterval => 'Intervalle';

  @override
  String get planNewPaceRep => 'Répétition';

  @override
  String get planNewPacesFallback =>
      'Allures estimées — ajoutez une course récente ou un temps objectif pour des cibles personnalisées.';

  @override
  String planNewVdot(String value) {
    return 'VDOT de Daniels : $value';
  }

  @override
  String get planNewRampLabel => 'Le plan face à votre entraînement récent';

  @override
  String planNewRampUnder(String peak, String recent) {
    return 'Ce plan culmine à $peak par semaine, en dessous des $recent par semaine que vous avez courus en moyenne ces quatre dernières semaines. Une épreuve objectif plus longue ou plus de jours d\'entraînement exploiteraient mieux cette base.';
  }

  @override
  String planNewRampElevated(String opening, String recent) {
    return 'La semaine 1 demande $opening contre vos $recent par semaine en moyenne ces quatre dernières semaines — c\'est une vraie marche. Allez-y progressivement, ou retirez un jour d\'entraînement.';
  }

  @override
  String planNewRampHigh(String opening, String recent) {
    return 'La semaine 1 demande $opening, bien au-dessus de vos $recent par semaine en moyenne ces quatre dernières semaines. Moins de jours d\'entraînement, une épreuve objectif plus courte, ou quelques semaines de fond d\'abord rendraient ce premier pas plus sûr.';
  }

  @override
  String get planNewWeekOutline => 'Aperçu des semaines';

  @override
  String planNewSessions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count séances',
      one: '$count séance',
    );
    return '$_temp0';
  }

  @override
  String get planNewTemplateCloning => 'Adoption…';

  @override
  String get planNewTemplateCloneFailed => 'Impossible d\'adopter ce modèle.';

  @override
  String get planLibraryTitle => 'Bibliothèque publique de plans';

  @override
  String get planLibrarySubheading =>
      'Plans publiés par d\'autres coureurs. Clonez-en un dans votre compte pour commencer à vous entraîner.';

  @override
  String get planLibrarySearchHint => 'Rechercher des plans par nom';

  @override
  String get planLibraryLoadError =>
      'Impossible de charger la bibliothèque. Réessayer.';

  @override
  String get planLibraryEmpty => 'Aucun plan publié pour l\'instant.';

  @override
  String planLibraryEmptySearch(String query) {
    return 'Aucun plan ne correspond à « $query ».';
  }

  @override
  String planLibraryByAuthor(String author) {
    return 'par $author';
  }

  @override
  String get planLibraryAnonymous => 'un coureur';

  @override
  String get planLibraryClone => 'Cloner dans mes plans';

  @override
  String get planLibraryCloning => 'Clonage…';

  @override
  String get planLibraryCloneSuccess => 'Plan cloné.';

  @override
  String planLibraryCloneFailed(String error) {
    return 'Échec du clonage : $error';
  }

  @override
  String get planLibraryStartDate => 'Date de début';

  @override
  String get planLibraryNotFound =>
      'Ce plan n\'est plus dans la bibliothèque publique.';

  @override
  String get planLibraryPreviewWeeks => 'Semaines';

  @override
  String planLibraryPreviewWeek(int n) {
    return 'Semaine $n';
  }

  @override
  String planLibraryPreviewWeekRuns(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return '$_temp0';
  }

  @override
  String get planDetailPublishLibraryLabel => 'Bibliothèque publique de plans';

  @override
  String get planDetailPublishLibrary => 'Publier dans la bibliothèque';

  @override
  String get planDetailPublishLibraryHint =>
      'Partagez les semaines et les séances de ce plan sous votre nom pour que chacun puisse le commencer. Vos dates, allures, temps visé et notes ne sont pas partagés.';

  @override
  String get planDetailPublishLibrarySuccess =>
      'Plan publié dans la bibliothèque publique. Votre plan personnel est inchangé.';

  @override
  String planDetailPublishLibraryFailed(String error) {
    return 'Échec de la publication : $error';
  }

  @override
  String get planDetailUnpublishLibrary => 'Retirer';

  @override
  String get planDetailUnpublishTitle => 'Retirer ce plan ?';

  @override
  String get planDetailUnpublishBody =>
      'Il quitte la bibliothèque publique. Toute personne qui ouvre un lien que vous avez partagé ne le trouvera plus, et une nouvelle publication crée un nouveau lien.';

  @override
  String get planDetailUnpublishSuccess =>
      'Retiré de la bibliothèque publique.';

  @override
  String planDetailUnpublishFailed(String error) {
    return 'Échec du retrait : $error';
  }

  @override
  String get planDetailAlreadyPublished =>
      'Ce plan est dans la bibliothèque publique.';

  @override
  String get plansBrowseLibrary => 'Parcourir la bibliothèque';

  @override
  String get plansBrowseLibraryDescription =>
      'Des plans partagés par d\'autres coureurs';

  @override
  String get planNewStarterTitle => 'Partir d\'un plan intégré';

  @override
  String get planNewStarterCreating => 'Création…';

  @override
  String get planNewStarterCreateFailed => 'Impossible de créer ce plan.';

  @override
  String get planNewReplaceActiveTitle => 'Remplacer votre plan actif ?';

  @override
  String get planNewReplaceActiveConfirm => 'Remplacer le plan';

  @override
  String get planNewReplaceActiveKeep => 'Garder l\'actuel';

  @override
  String get planOverlapTitle => 'Ces dates chevauchent un plan actif';

  @override
  String planOverlapBody(String start, String end) {
    return 'Votre nouveau plan va du $start au $end. Un seul plan peut être actif par jour, et le nouveau chevauche :';
  }

  @override
  String planOverlapPlanLine(String name, String range) {
    return '$name : $range';
  }

  @override
  String get planOverlapReplaceHint =>
      'Remplacer marque les plans qui se chevauchent comme abandonnés. Vous les retrouverez toujours dans Gérer les plans.';

  @override
  String planOverlapTrimHint(String name, String date) {
    return 'Terminez $name plus tôt pour conserver ses semaines effectuées et supprimer ses séances après le $date, ou remplacez-le pour le marquer comme abandonné.';
  }

  @override
  String planOverlapTrim(String name, String date) {
    return 'Terminer $name le $date';
  }

  @override
  String planOverlapTrimMany(String date) {
    return 'Les terminer le $date';
  }

  @override
  String planOverlapTrimHintMany(String date) {
    return 'Terminez-les plus tôt pour conserver leurs semaines effectuées et supprimer leurs séances après le $date, ou remplacez-les pour les marquer comme abandonnés.';
  }

  @override
  String get planOverlapConflict =>
      'Un autre plan actif couvre désormais ces dates. Vérifiez vos plans et réessayez.';

  @override
  String planOverlapTrimBlocked(String plan, String date) {
    return '$plan comporte des séances effectuées après le $date. Remplacez-le plutôt, ou commencez le nouveau plan plus tard.';
  }

  @override
  String planOverlapTrimBlockedUnnamed(String date) {
    return 'Le plan que vous avez choisi de terminer plus tôt comporte des séances effectuées après le $date. Remplacez-le plutôt, ou commencez le nouveau plan plus tard.';
  }

  @override
  String get planDetailDuplicateWeekOverlap =>
      'Dupliquer cette semaine ferait empiéter le plan sur les dates d\'un autre plan actif. Déplacez ou terminez d\'abord ce plan.';

  @override
  String get planNewImportButton => 'Importer un plan';

  @override
  String get planImportTitle => 'Importer un plan';

  @override
  String get planImportIntro =>
      'Collez un plan exporté depuis l\'app web, ou un tableau avec les colonnes Week, Date et Type. Chargez-le pour vérifier les semaines avant de le créer.';

  @override
  String get planImportPasteLabel => 'Tableau du plan ou JSON';

  @override
  String get planImportLoad => 'Charger';

  @override
  String planImportParseError(String detail) {
    return 'Impossible de lire ce plan : $detail';
  }

  @override
  String planImportErrorBadDistance(String cell) {
    return 'Impossible de lire la distance « $cell ».';
  }

  @override
  String planImportErrorBadPace(String cell) {
    return 'Impossible de lire l\'allure « $cell ». Utilisez m:ss.';
  }

  @override
  String planImportErrorDuplicateColumn(String column) {
    return 'La colonne « $column » apparaît deux fois.';
  }

  @override
  String planImportErrorMissingColumn(String column) {
    return 'Le tableau n\'a pas de colonne « $column ».';
  }

  @override
  String planImportErrorRaceNameTooLong(String name, String max) {
    return 'Le nom d\'épreuve « $name » dépasse $max caractères.';
  }

  @override
  String planImportErrorBadRacePriority(String cell) {
    return 'Impossible de lire la priorité d\'épreuve « $cell ». Utilisez A, B ou C.';
  }

  @override
  String planImportErrorBadGoalTime(String cell) {
    return 'Impossible de lire le temps visé « $cell ». Utilisez h:mm:ss.';
  }

  @override
  String planImportErrorBadWeek(String cell) {
    return 'Impossible de lire le numéro de semaine « $cell ».';
  }

  @override
  String planImportErrorBadDate(String cell) {
    return 'Impossible de lire la date « $cell ». Utilisez AAAA-MM-JJ.';
  }

  @override
  String planImportErrorUnknownKind(String cell) {
    return '« $cell » n\'est pas un type de séance connu de l\'application.';
  }

  @override
  String planImportErrorRaceFieldsOnNonRace(String date) {
    return 'Épreuve, priorité et objectif ne s\'appliquent qu\'aux lignes d\'épreuve, et la séance du $date n\'est pas une épreuve.';
  }

  @override
  String get planImportErrorNoRows =>
      'Aucune ligne de séance trouvée. Collez un tableau avec les colonnes Week, Date et Type.';

  @override
  String get planImportErrorNoGoalDistance =>
      'Impossible de déterminer la distance visée par le plan.';

  @override
  String planImportErrorBeforeStart(String date, String start) {
    return 'La séance du $date est antérieure à la date de début du plan, le $start.';
  }

  @override
  String get planImportErrorNotJson => 'Ce n\'est pas du JSON valide.';

  @override
  String get planImportErrorNoWorkoutsArray =>
      'Le JSON n\'a pas de liste « workouts ».';

  @override
  String get planImportErrorBadJsonShape =>
      'Les séances du JSON ne sont pas au format d\'export.';

  @override
  String planImportErrorBadTaperStamp(String value, String date) {
    return 'Impossible de lire la date d\'affûtage « $value » du $date.';
  }

  @override
  String planImportPreviewDates(String start, String end) {
    return 'Du $start au $end';
  }

  @override
  String planImportPreviewCounts(int weeks, int workouts) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other: '$weeks semaines',
      one: '$weeks semaine',
    );
    String _temp1 = intl.Intl.pluralLogic(
      workouts,
      locale: localeName,
      other: '$workouts séances',
      one: '$workouts séance',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String planImportPreviewWeek(int week, int workouts) {
    String _temp0 = intl.Intl.pluralLogic(
      workouts,
      locale: localeName,
      other: '$workouts séances',
      one: '$workouts séance',
    );
    return 'Semaine $week : $_temp0';
  }

  @override
  String planImportPreviewRace(String name, String date) {
    return 'Épreuve : $name, $date';
  }

  @override
  String get planImportPreviewRaceUnnamed => 'Épreuve sans nom';

  @override
  String get planImportCreate => 'Créer le plan';

  @override
  String get planImportCreateFailed =>
      'Impossible de créer le plan. Vérifiez votre connexion et réessayez.';

  @override
  String get planOverlapLookupFailed =>
      'Impossible de vérifier vos plans actifs pour ces dates. Vérifiez votre connexion et réessayez.';

  @override
  String get planNewStarterC25k => 'Couch to 5K (débutant marche-course)';

  @override
  String get planNewStarterHalf12 => 'Semi-marathon — 12 semaines';

  @override
  String get planNewStarterMarathon16 => 'Marathon — 16 semaines';

  @override
  String get planDetailTimeoutError =>
      'Délai de connexion dépassé. Vérifiez votre réseau et réessayez.';

  @override
  String get planDetailLoadError =>
      'Impossible de charger ce plan. Touchez Réessayer.';

  @override
  String get planDetailNotFound => 'Plan introuvable.';

  @override
  String planDetailLongestLongRun(String distance) {
    return 'Sortie longue la plus longue : $distance';
  }

  @override
  String get planDetailPublishTooltip => 'Publier comme modèle de club';

  @override
  String get planDetailRacesTitle => 'Épreuves de ce plan';

  @override
  String planDetailRacePriority(String priority) {
    return 'Priorité $priority';
  }

  @override
  String planDetailDaysPerWeek(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count jours/sem.',
      one: '$count jour/sem.',
    );
    return '$_temp0';
  }

  @override
  String get planDetailCurrentWeek => 'Cette semaine';

  @override
  String get planDetailToday => 'AUJOURD\'HUI';

  @override
  String planDetailWeek(int number) {
    return 'Semaine $number';
  }

  @override
  String planDetailDriftOverFlag(int pct) {
    return '$pct% au-dessus du plan cette semaine pour l\'instant — levez le pied les jours faciles pour ne pas creuser un trou de fatigue.';
  }

  @override
  String planDetailDriftUnderFlag(String done, String planned) {
    return 'Cette semaine, vous en êtes à $done sur les $planned prévus à ce stade.';
  }

  @override
  String get planDetailMissedLongMakeUp =>
      'Vous avez manqué la sortie longue de la semaine — casez-la si possible. C\'est la séance la plus importante.';

  @override
  String get planDetailMissedLongTaper =>
      'Vous avez manqué une sortie longue, mais vous êtes en affûtage — laissez tomber et gardez votre fraîcheur pour le jour J.';

  @override
  String get planDetailMissedLongRecovery =>
      'Vous avez manqué une sortie longue — n\'essayez pas de la rattraper. Une semaine de récupération arrive et votre corps en profitera.';

  @override
  String get planDetailReplan => 'Replanifier les semaines restantes';

  @override
  String get planDetailAdaptiveReplan => 'Re-planification adaptative';

  @override
  String get planDetailAdjustPlan => 'Ajuster le plan';

  @override
  String get planDetailAdjustPlanIntro =>
      'Choisissez le changement qui correspond à ce qui s\'est passé. Chaque option indique ce qu\'elle modifie.';

  @override
  String get planDetailAdjustReplanDesc =>
      'Rattrape une sortie longue manquée, ou allège la semaine suivante si vous avez couru plus que prévu. À utiliser quand une semaine ne s\'est pas passée comme prévu.';

  @override
  String get planDetailAdjustAdaptiveDesc =>
      'Regarde vos trois dernières semaines terminées et propose des changements quand au moins deux étaient au-dessus ou en dessous du plan, pour qu\'une semaine atypique ne déplace pas votre plan. À utiliser quand vous déviez du plan depuis un moment.';

  @override
  String get planDetailRaceTaper => 'Affûtage autour des épreuves B/C';

  @override
  String get planDetailAdjustRaceTaperDesc =>
      'Allège les jours qui précèdent chaque prochaine épreuve B ou C et ceux qui la suivent, pour que vous la couriez avec de la fraîcheur et récupériez avant la reprise de l\'entraînement. Votre épreuve A et son affûtage restent inchangés.';

  @override
  String get planDetailRaceTaperNone =>
      'Aucune prochaine épreuve B ou C n\'a besoin d\'affûtage.';

  @override
  String get planDetailRaceTaperPreviewTitle =>
      'Affûtage et récupération proposés';

  @override
  String planDetailRaceTaperPre(String change, String race) {
    return '$change — affûtage pour $race';
  }

  @override
  String planDetailRaceTaperShakeout(String change, String race) {
    return '$change — footing de déblocage avant $race';
  }

  @override
  String planDetailRaceTaperPost(String change, String race) {
    return '$change — récupération après $race';
  }

  @override
  String get planDetailRaceTaperNotesCleared => 'Notes effacées';

  @override
  String planDetailHeroNextRace(String name) {
    return 'Prochaine épreuve : $name';
  }

  @override
  String get planDetailAdjustPauseDesc =>
      'Met le plan en attente sans rien supprimer, jusqu\'à ce que vous le repreniez. À utiliser en cas de maladie, de blessure ou de voyage.';

  @override
  String get planDetailAdjustResumeDesc =>
      'Refait de ce plan votre plan actif. À utiliser quand vous êtes prêt à le reprendre.';

  @override
  String get planDetailPausePlan => 'Mettre le plan en pause';

  @override
  String get planDetailResumePlan => 'Reprendre le plan';

  @override
  String get planDetailPauseDone => 'Plan mis en pause.';

  @override
  String get planDetailResumeDone => 'Plan repris.';

  @override
  String get planDetailResumeOverlap =>
      'Un autre plan actif chevauche ces dates. Mettez-le d\'abord en pause, terminez-le ou avancez sa date de fin.';

  @override
  String get planDetailAdaptiveOnTrack =>
      'Vos dernières semaines sont conformes au plan — aucun ajustement nécessaire.';

  @override
  String get planDetailAdaptiveNoSafeChange =>
      'Vous avez récemment dévié du plan, mais aucun ajustement sûr n\'est possible pour l\'instant.';

  @override
  String get planDetailAdaptiveFitnessHeld =>
      'Mis en pause — vous accumulez de la fatigue en ce moment, augmenter le volume n\'est pas conseillé.';

  @override
  String get planDetailAdaptiveReasonUnder =>
      'en dessous de votre plan depuis plusieurs semaines';

  @override
  String get planDetailAdaptiveReasonOver =>
      'au-dessus de votre plan depuis plusieurs semaines';

  @override
  String get planDetailAdaptiveConfidenceHigh => 'confiance élevée';

  @override
  String get planDetailAdaptiveConfidenceMedium => 'confiance moyenne';

  @override
  String planDetailAdaptiveBadge(String reason, String confidence) {
    return 'D\'après une tendance — vous avez été $reason ($confidence)';
  }

  @override
  String get planDetailReplanOnTrack =>
      'Votre plan est sur la bonne voie — rien à ajuster.';

  @override
  String get planDetailReplanRunsUnavailable =>
      'Impossible de charger vos courses récentes : le plan ne peut pas encore être comparé à celles-ci. Réessayez dans un instant.';

  @override
  String planDetailReplanApplied(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n séances ajustées',
      one: '$n séance ajustée',
    );
    return '$_temp0';
  }

  @override
  String get planNudgeUnderTitle => 'Un peu moins que prévu';

  @override
  String planNudgeUnderBody(int n, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n semaines',
      one: '$n semaine',
    );
    return 'Vous avez couru moins que prévu $_temp0 sur les $total dernières. Un ajustement des semaines à venir vous est proposé.';
  }

  @override
  String get planNudgeAnchorUnderTitle =>
      'Semaine dernière plus courte que prévu';

  @override
  String get planNudgeAnchorUnderBody =>
      'Les semaines à venir progressent encore à partir du plan, pas de ce que vous avez couru. Une modification est proposée pour repartir plutôt de la semaine dernière.';

  @override
  String get planNudgeAnchorReturnTitle => 'Reprendre votre plan en douceur';

  @override
  String planNudgeAnchorReturnBody(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n semaines',
      one: '$n semaine',
    );
    return 'Vous avez quitté le plan pendant $_temp0. Une modification est proposée pour que les semaines à venir repartent de ce que vous avez couru en dernier.';
  }

  @override
  String get planNudgeEaseTitle => 'Une grosse semaine';

  @override
  String get planNudgeEaseBody =>
      'Vous avez couru nettement plus que prévu la semaine dernière. Alléger les courses moins longues de la semaine prochaine aide votre corps à l\'assimiler.';

  @override
  String get planNudgeRestTitle => 'Courir les jours de repos';

  @override
  String planNudgeRestBody(int n, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n semaines',
      one: '$n semaine',
    );
    return 'Vous avez couru des jours de repos $_temp0 sur les $total dernières. Ces courses comptent dans votre semaine, mais c\'est au repos que l\'entraînement porte ses fruits.';
  }

  @override
  String get planNudgeReview => 'Voir les changements';

  @override
  String get planNudgeDismiss => 'Masquer';

  @override
  String get planNudgeDismissA11y => 'Masquer cette suggestion';

  @override
  String get planNudgeDismissFailed =>
      'Impossible de masquer cette suggestion. Réessayez.';

  @override
  String planWorkoutOverrun(String distance) {
    return '+$distance';
  }

  @override
  String planWorkoutOverrunA11y(String distance) {
    return '$distance de plus que prévu';
  }

  @override
  String get planDetailReplanPreviewTitle => 'Changements proposés';

  @override
  String planDetailReplanMakeUp(String from, String to) {
    return 'Sortie longue $from → $to — rattraper une sortie longue manquée';
  }

  @override
  String planDetailReplanAnchor(String from, String to) {
    return '$from → $to — repartir de ce que vous avez couru';
  }

  @override
  String planDetailAnchorUnderNote(String km) {
    return 'Votre dernière semaine de course s\'est terminée à $km, bien en dessous du plan. Ces semaines repartent désormais de là, à environ 10 % de plus par semaine, jusqu\'à rejoindre le plan. L\'affûtage reste tel que prévu.';
  }

  @override
  String planDetailAnchorReturnNote(int n, String km) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n semaines',
      one: '$n semaine',
    );
    return 'Vous avez quitté le plan pendant $_temp0. Ces semaines reprennent à environ la moitié des $km courus lors de votre dernière semaine, puis progressent d\'environ 10 % par semaine. L\'affûtage reste tel que prévu.';
  }

  @override
  String planDetailReplanEase(String from, String to) {
    return '$from → $to — alléger après un excès de volume';
  }

  @override
  String get planDetailReplanCancel => 'Annuler';

  @override
  String get planDetailReplanApply => 'Appliquer les changements';

  @override
  String get planDetailDuplicateWeek => 'Dupliquer la semaine';

  @override
  String planDetailDuplicateWeekDone(int n) {
    return 'Semaine $n dupliquée';
  }

  @override
  String get planDetailDuplicateConfirmTitle => 'Dupliquer cette semaine ?';

  @override
  String planDetailDuplicateConfirmMessage(int n) {
    return 'Cela insère une copie de la semaine $n et décale chaque semaine suivante et la date de votre épreuve de 7 jours.';
  }

  @override
  String get planDetailDuplicateConfirm => 'Dupliquer';

  @override
  String planDetailBulkFailed(String error) {
    return 'Impossible de mettre à jour le plan : $error';
  }

  @override
  String get planDetailEditTooltip => 'Modifier la séance';

  @override
  String get planDetailPublishLoadClubsTimeout =>
      'Impossible de charger vos clubs — vérifiez votre réseau.';

  @override
  String get planDetailPublishLoadClubsFailed =>
      'Impossible de charger vos clubs.';

  @override
  String get planDetailPublishNoClubs =>
      'Vous devez être propriétaire ou administrateur d\'un club pour publier un modèle.';

  @override
  String planDetailPublishSuccess(String name) {
    return '« $name » publié comme modèle de club.';
  }

  @override
  String planDetailPublishFailed(String error) {
    return 'Échec de la publication : $error';
  }

  @override
  String get planDetailPublishPickerTitle => 'Publier dans un club';

  @override
  String get planDetailPublishPickerBody =>
      'Les membres du club pourront adopter ce plan comme le leur.';

  @override
  String planDetailPublishPickerMembers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count membres',
      one: '$count membre',
    );
    return '$_temp0';
  }

  @override
  String get planDetailPublishCancel => 'Annuler';

  @override
  String get workoutTimeoutError =>
      'Délai de connexion dépassé. Vérifiez votre réseau et réessayez.';

  @override
  String get workoutLoadError =>
      'Impossible de charger cette séance. Touchez Réessayer.';

  @override
  String get workoutNotFound => 'Séance introuvable.';

  @override
  String get workoutMetricDistance => 'Distance';

  @override
  String get workoutMetricDuration => 'Durée';

  @override
  String get workoutMetricTargetPace => 'Allure cible';

  @override
  String get workoutMetricEffort => 'Effort';

  @override
  String get workoutMetricHeartRate => 'Fréquence cardiaque';

  @override
  String workoutUpdatedByCoach(String date) {
    return 'Modifiée par votre coach le $date';
  }

  @override
  String workoutTargetRpeBetween(int min, int max) {
    return 'Effort $min–$max/10';
  }

  @override
  String workoutTargetRpeExact(int value) {
    return 'Effort $value/10';
  }

  @override
  String workoutTargetRpeAtMost(int max) {
    return 'Effort jusqu\'à $max/10';
  }

  @override
  String workoutTargetRpeAtLeast(int min) {
    return 'Effort $min/10 ou plus';
  }

  @override
  String workoutTargetHrBetween(int min, int max) {
    return '$min–$max bpm';
  }

  @override
  String workoutTargetHrExact(int value) {
    return '$value bpm';
  }

  @override
  String workoutTargetHrAtMost(int max) {
    return 'Plafond $max bpm';
  }

  @override
  String workoutTargetHrAtLeast(int min) {
    return 'Au moins $min bpm';
  }

  @override
  String get workoutCompleted => 'Terminée';

  @override
  String get workoutUnlink => 'Dissocier';

  @override
  String get workoutUnlinkTitle => 'Dissocier la course';

  @override
  String get workoutUnlinkBody =>
      'Dissocier la course associée ? La séance réapparaîtra comme non effectuée.';

  @override
  String get workoutUnlinkError =>
      'Impossible de dissocier la course. Réessayez.';

  @override
  String get workoutMarkDone => 'Marquer comme fait';

  @override
  String get workoutMarkNotDone => 'Marquer comme non fait';

  @override
  String get workoutUpdateError =>
      'Impossible de mettre à jour la séance. Réessayez.';

  @override
  String get workoutSkipped => 'Ignorée';

  @override
  String get workoutSkip => 'Ignorer cette séance';

  @override
  String get workoutUnskip => 'Ne plus ignorer';

  @override
  String get workoutSkipError =>
      'Impossible de mettre à jour le statut de la séance. Réessayez.';

  @override
  String get workoutRelink => 'Réassocier';

  @override
  String get workoutRelinkTitle => 'Associer une autre course';

  @override
  String get workoutRelinkHint =>
      'Choisissez une course proche de la date de cette séance pour la compter comme cette séance. Les courses déjà associées à une autre séance ne sont pas affichées.';

  @override
  String get workoutRelinkLoading => 'Recherche de vos courses…';

  @override
  String get workoutRelinkError =>
      'Impossible de charger vos courses. Réessayez.';

  @override
  String get workoutRelinkSaveError =>
      'Impossible d\'associer cette course. Réessayez.';

  @override
  String get workoutRelinkEmpty => 'Aucune course éligible près de cette date.';

  @override
  String get workoutRelinkCurrent => 'Actuelle';

  @override
  String get workoutStart => 'Démarrer la séance';

  @override
  String get workoutSectionNotes => 'Notes';

  @override
  String get workoutSectionStructure => 'Structure';

  @override
  String get workoutSectionHowTo => 'Comment la courir';

  @override
  String get workoutStructWarmup => 'Échauffement';

  @override
  String get workoutStructRepeats => 'Répétitions';

  @override
  String get workoutStructSteady => 'Régulier';

  @override
  String get workoutStructCooldown => 'Retour au calme';

  @override
  String get workoutAdviceEasy =>
      'Allure de conversation. Si vous ne pouvez pas tenir une conversation, vous courez trop vite.';

  @override
  String get workoutAdviceLong =>
      'Restez détendu. Visez une respiration régulière. Réduisez la distance de 10 % si le temps est mauvais ou si vous êtes courbaturé — ne sautez pas la séance.';

  @override
  String get workoutAdviceTempo =>
      '« Confortablement difficile ». Vous devez sentir que vous pourriez tenir l\'allure environ une heure à effort maximal, mais pas plus.';

  @override
  String get workoutAdviceInterval =>
      'Courez les répétitions assez fort pour que la dernière ressemble à la première. Ne choisissez pas une allure que vous ne pouvez tenir que deux ou trois répétitions.';

  @override
  String get workoutAdviceMarathonPace =>
      'Calez-vous exactement sur l\'allure marathon objectif. C\'est une répétition — ni plus vite, ni plus lentement.';

  @override
  String get workoutAdviceWalkRun =>
      'Alternez course facile et marche sur les intervalles chronométrés. Les pauses de marche font partie de la séance — prenez-les même si vous vous sentez en forme.';

  @override
  String get planDetailWeekAdviceRace =>
      'Semaine de l\'épreuve — faites confiance au travail accompli.';

  @override
  String get planDetailWeekAdviceTaper =>
      'Affûtage — le volume baisse, le tranchant reste.';

  @override
  String get planDetailWeekAdviceGraduation =>
      'Dernière semaine — elle se termine par vos premiers 5 km.';

  @override
  String get planDetailWeekAdviceWalkBreaks =>
      'Prenez les pauses de marche même quand vous vous sentez bien — elles rendent la course tenable.';

  @override
  String get planDetailWeekAdviceBackToBack =>
      'Week-end back-to-back — deux sorties longues sur deux jours consécutifs, la seconde sur des jambes fatiguées.';

  @override
  String get planDetailWeekAdviceStepBack =>
      'Semaine d\'assimilation — le volume baisse pour récupérer avant le prochain bloc.';

  @override
  String get workoutAdviceTimeOnFeet =>
      'Temps sur les pieds en endurance facile : la durée est l\'objectif, pas l\'allure. Entraînez-vous au ravitaillement du jour J.';

  @override
  String get workoutAdviceBackToBack =>
      'Demain aussi, c\'est une sortie longue. Courez facile aujourd\'hui et gardez des réserves : le but de ces deux jours est de courir longtemps demain sur des jambes fatiguées.';

  @override
  String get workoutAdviceUltraRace =>
      'Courez aux sensations et ravitaillez-vous tôt — le chrono suivra.';

  @override
  String get workoutAdviceRace =>
      'Faites confiance au plan. Ne courez pas après un record dès le premier kilomètre.';

  @override
  String get workoutAdviceRest =>
      'Jour de repos — si vous devez bouger, marchez ou étirez-vous.';

  @override
  String get coachTitle => 'Coach IA';

  @override
  String get coachNewConversation => 'Nouvelle conversation';

  @override
  String get coachConsentHeadline =>
      'Avant d\'utiliser les fonctionnalités d\'IA';

  @override
  String get coachConsentIntro =>
      'Les fonctionnalités d\'IA de Threkir transmettent une partie de vos données à Anthropic, notre fournisseur de modèles d\'IA aux États-Unis, afin qu\'il puisse rédiger pour vous les réponses du coach et les suggestions des autres fonctionnalités d\'IA. Selon la fonctionnalité utilisée, cette partie comprend :';

  @override
  String get coachConsentBulletProfile =>
      'Uniquement si vous avez donné votre consentement aux données de santé : votre date de naissance et vos zones de fréquence cardiaque configurées, si vous les avez définies.';

  @override
  String get coachConsentBulletRuns =>
      'Un aperçu de vos courses les plus récentes : la date, la distance, la durée, le type d\'activité, le dénivelé positif, si la course a eu lieu en intérieur et son déroulement par rapport à une séance prévue, ainsi que votre fréquence cardiaque moyenne (uniquement si vous avez donné votre consentement aux données de santé).';

  @override
  String get coachConsentBulletPlan =>
      'Le ou les plans d\'entraînement que vous avez sélectionnés : pour chaque plan, son nom, son statut, l\'épreuve visée et le temps visé, le temps récent sur 5 km et le score de forme à partir desquels il a été construit, ses dates, ses jours d\'entraînement, ses règles et ses notes ; pour chaque semaine, la phase, la distance cible et les notes ; et pour chaque séance, la date, le type, les objectifs, la structure, les notes, le nom et la priorité de l\'épreuve, et si vous l\'avez effectuée ou ignorée, ainsi que les objectifs de fréquence cardiaque (uniquement si vous avez donné votre consentement aux données de santé).';

  @override
  String get coachConsentBulletMessages =>
      'Les messages que vous envoyez au coach, y compris tout ce que vous écrivez sur votre santé ou vos blessures ; n\'y mettez donc rien que vous préféreriez ne pas partager.';

  @override
  String get coachConsentBulletRoutes =>
      'Pour l\'assistant d\'itinéraires : le nom et les caractéristiques du parcours, la demande que vous saisissez et une indication de lieu approximative — jamais vos coordonnées précises.';

  @override
  String get coachConsentBulletPlanRequest =>
      'Pour l\'assistant de plan : la description du plan que vous saisissez (épreuve visée, temps visés et récents, nombre de jours où vous pouvez vous entraîner), uniquement pour remplir les paramètres du plan — le plan lui-même est créé par le générateur de Threkir, pas par l\'IA.';

  @override
  String get coachConsentBulletPlatePhoto =>
      'Pour la saisie par photo de repas : la photo de votre repas que vous choisissez, envoyée uniquement pour estimer ce qu\'il y a dans l\'assiette. La position et les données de l\'appareil photo sont retirées avant l\'envoi, Threkir ne conserve pas la photo et rien n\'est enregistré tant que vous n\'avez pas vérifié et enregistré.';

  @override
  String get coachConsentBulletCoachSettings =>
      'Vos unités de distance, votre fréquence cardiaque au repos et maximale (uniquement si vous avez donné votre consentement aux données de santé), votre objectif de distance hebdomadaire et la personnalité du coach que vous avez choisie.';

  @override
  String get coachConsentBulletLifts =>
      'Un résumé de vos séances de musculation les plus récentes : la date, le nom de la séance, le nombre d\'exercices et de séries, et le poids total soulevé.';

  @override
  String get coachConsentBulletNutrition =>
      'Uniquement si vous avez donné votre consentement aux données de santé : un résumé sur 7 jours de votre journal alimentaire (jours renseignés et moyennes des calories, protéines, glucides et lipides), jamais les repas individuels.';

  @override
  String get coachConsentBulletPlanEdit =>
      'Pour les ajustements de plan par IA : les prochaines séances du plan que vous modifiez (dates, types et distances) et la modification que vous saisissez, uniquement pour proposer des changements que vous vérifiez avant tout enregistrement — l\'IA ne peut ni ajouter de séances ni fixer d\'allures.';

  @override
  String get coachConsentProcessing =>
      'Les éléments marqués « uniquement si vous avez donné votre consentement aux données de santé » sont des données de santé : en acceptant, vous consentez explicitement à ce qu\'ils soient envoyés à Anthropic pour ces fonctionnalités. Anthropic traite les données pour le compte de Threkir selon ses conditions de traitement des données, n\'entraîne pas ses modèles sur celles-ci et les supprime dans un délai de 30 jours (plus longtemps uniquement pour les contenus signalés par ses systèmes de sécurité). Vous pouvez retirer ce consentement à tout moment sur votre page Compte ; cela empêche tout envoi ultérieur, mais n\'annule pas ce qui a déjà été envoyé. Tous les détails, y compris les garanties encadrant le transfert, figurent dans notre politique de confidentialité.';

  @override
  String get coachConsentAction =>
      'Touchez « J\'accepte » pour continuer. Touchez Annuler pour quitter la page sans envoyer de données.';

  @override
  String get coachConsentCancel => 'Annuler';

  @override
  String get coachConsentAccept =>
      'J\'accepte — activer les fonctionnalités d\'IA';

  @override
  String get coachConsentSaving => 'Enregistrement du consentement…';

  @override
  String aiDisclosureRecordFailed(Object error) {
    return 'Impossible d\'enregistrer le consentement : $error';
  }

  @override
  String get coachNoPlanOption => 'Aucun plan (courses récentes uniquement)';

  @override
  String get coachSeasonOption =>
      'Ma saison (plan actuel et les plans prévus ensuite)';

  @override
  String get coachSeasonName => 'Ma saison';

  @override
  String coachPlanActive(String name) {
    return '$name · actif';
  }

  @override
  String coachPlanDone(String name) {
    return '$name · terminé';
  }

  @override
  String get coachNewChatTooltip => 'Nouveau chat';

  @override
  String get coachHistoryTooltip => 'Historique des chats';

  @override
  String get coachNewChat => 'Nouveau chat';

  @override
  String coachActiveThread(String suffix) {
    return 'Actif$suffix';
  }

  @override
  String get coachArchiveTapToView => 'Toucher pour voir';

  @override
  String get coachHistoryLoadFailed =>
      'Impossible de charger vos conversations passées.';

  @override
  String get coachArchiveActions => 'Actions de la conversation';

  @override
  String get coachArchiveDelete => 'Supprimer la conversation';

  @override
  String get coachArchiveDeleteTitle => 'Supprimer cette conversation ?';

  @override
  String get coachArchiveDeleteBody =>
      'Cette conversation archivée sera définitivement supprimée.';

  @override
  String get coachContextNoPlan => 'Aucun plan';

  @override
  String coachContextPlanWeeks(String name, int weeks) {
    return '$name · $weeks sem.';
  }

  @override
  String get coachSeasonHint =>
      'Une autre épreuve après ce plan ? Touchez « Ajouter à ma saison » sur l\'épreuve, et « Ma saison » apparaîtra ici.';

  @override
  String get coachSeasonHintAction => 'Trouver une épreuve';

  @override
  String get coachPlanPickerTooltip => 'Contexte du plan';

  @override
  String get coachContextNoRuns => 'Aucune course';

  @override
  String coachContextLastRuns(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dernières courses',
      one: '$count dernière course',
    );
    return '$_temp0';
  }

  @override
  String get coachRunsWindowTitle => 'Courses lues par le coach';

  @override
  String get coachContextHr => 'FC';

  @override
  String coachContextWeeklyGoal(String distance, String unit) {
    return '$distance $unit/sem.';
  }

  @override
  String coachArchiveBanner(String label) {
    return 'Consultation des archives · $label · lecture seule';
  }

  @override
  String get coachBackToActive => 'Retour à l\'actif';

  @override
  String get coachLimitReachedPro =>
      'Limite quotidienne atteinte. Revenez demain.';

  @override
  String get coachLimitReachedFree =>
      'Limite quotidienne atteinte. Pro offre un plafond plus élevé.';

  @override
  String coachMessagesLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count messages restants aujourd\'hui',
      one: '$count message restant aujourd\'hui',
    );
    return '$_temp0';
  }

  @override
  String get coachTierLoadFailed => 'Impossible de vérifier si vous avez Pro.';

  @override
  String get coachUsageLoadFailed =>
      'Impossible de vérifier combien de messages il vous reste aujourd\'hui.';

  @override
  String get coachEmptyPromptPlan =>
      'Posez des questions sur la séance du jour, votre allure ou la comparaison de vos courses récentes au plan.';

  @override
  String get coachEmptyPromptNoPlan =>
      'Posez des questions sur vos courses récentes, l\'allure des courses faciles ou les bases de l\'entraînement.';

  @override
  String get coachSuggestPlanRest =>
      'Dois-je courir demain ou prendre un jour de repos ?';

  @override
  String get coachSuggestPlanOnTrack =>
      'Suis-je en bonne voie pour mon temps objectif ?';

  @override
  String get coachSuggestPlanLongRun =>
      'Pourquoi la sortie longue de cette semaine est-elle importante ?';

  @override
  String get coachSuggestPlanToday =>
      'Sur quoi me concentrer pour la séance d\'aujourd\'hui ?';

  @override
  String get coachSuggestNoPlanLastRun =>
      'Comment s\'est passée ma dernière course ?';

  @override
  String get coachSuggestNoPlanEasyPace =>
      'À quelle allure faire mes courses faciles ?';

  @override
  String get coachSuggestNoPlanWeekOff =>
      'Je n\'ai pas couru depuis une semaine — que faire ?';

  @override
  String get coachSuggestNoPlanTempo => 'Qu\'est-ce qu\'une séance de tempo ?';

  @override
  String get coachSuggestNewFirstRun =>
      'Je n\'ai jamais couru — par où commencer ?';

  @override
  String get coachSuggestNewFirstFeel =>
      'Comment ma première course devrait-elle se ressentir ?';

  @override
  String get coachSuggestNewHowOften =>
      'À quelle fréquence courir quand on débute ?';

  @override
  String get coachSuggestNewWalkRun =>
      'Est-ce que je peux marcher pendant mes courses ?';

  @override
  String get coachSuggestBuildHalfPlan =>
      'Créez-moi un plan d\'entraînement pour un semi-marathon';

  @override
  String get coachSuggestBuildFirst5kPlan =>
      'Créez-moi un plan débutant pour courir mes premiers 5 km';

  @override
  String get coachSuggestPlanNextRace =>
      'Aidez-moi à planifier ma prochaine épreuve';

  @override
  String get coachEditMessageLabel => 'Modifier votre message';

  @override
  String get coachEditCancel => 'Annuler';

  @override
  String get coachEditSaveResend => 'Enregistrer et renvoyer';

  @override
  String get coachActionCopy => 'Copier';

  @override
  String get coachActionEdit => 'Modifier';

  @override
  String get coachActionRegenerate => 'Régénérer';

  @override
  String get coachActionHelpful => 'Utile';

  @override
  String get coachActionNotHelpful => 'Pas utile';

  @override
  String get coachComposerHintLimit => 'Limite quotidienne atteinte';

  @override
  String get coachComposerHint => 'Demandez à Coach…';

  @override
  String get coachArchiveTitle => 'Démarrer une nouvelle conversation ?';

  @override
  String get coachArchiveBody =>
      'Le chat actuel passe dans l\'historique. Vous pourrez le retrouver depuis la barre latérale.';

  @override
  String get coachArchiveCancel => 'Annuler';

  @override
  String get coachArchiveConfirm => 'Nouveau chat';

  @override
  String get coachSignInFirst => 'Veuillez d\'abord vous connecter.';

  @override
  String get coachSessionExpired =>
      'Votre session a expiré. Veuillez vous reconnecter.';

  @override
  String coachDailyLimitError(int limit) {
    String _temp0 = intl.Intl.pluralLogic(
      limit,
      locale: localeName,
      other: '$limit messages',
      one: '$limit message',
    );
    return 'Limite quotidienne atteinte ($_temp0). Revenez demain !';
  }

  @override
  String coachGenericError(int code) {
    return 'Erreur du Coach ($code)';
  }

  @override
  String get coachUnavailable =>
      'Le Coach est indisponible pour le moment. Réessayez dans un instant.';

  @override
  String get coachStaleThread =>
      'Cette conversation n\'est plus à jour. Rouvrez le Coach et réessayez.';

  @override
  String get coachTransportError =>
      'Impossible de joindre le Coach. Vérifiez votre connexion et réessayez.';

  @override
  String get coachStreamFailed =>
      'La réponse du Coach a été interrompue. Votre question est toujours là.';

  @override
  String get coachNewConversationFailed =>
      'Impossible de démarrer une nouvelle conversation.';

  @override
  String get coachOpenArchiveFailed => 'Impossible d\'ouvrir l\'archive.';

  @override
  String get coachJumpToLatest => 'Aller au dernier message';

  @override
  String coachArchiveDeleteFailed(String error) {
    return 'Impossible de supprimer l\'archive : $error';
  }

  @override
  String get coachReactionFailed =>
      'Impossible d\'enregistrer votre réaction. Réessayez.';

  @override
  String get coachCopied => 'Copié dans le presse-papiers';

  @override
  String get settingsAccountTitle => 'Compte';

  @override
  String get settingsAccountBackendNotConfigured => 'Backend non configuré';

  @override
  String get settingsAccountSignOutFailed =>
      'Échec de la déconnexion — vérifiez votre connexion';

  @override
  String get settingsAccountChangePassword => 'Changer le mot de passe';

  @override
  String get settingsAccountNewPassword => 'Nouveau mot de passe';

  @override
  String get settingsAccountConfirm => 'Confirmer';

  @override
  String get settingsAccountCancel => 'Annuler';

  @override
  String get settingsAccountSave => 'Enregistrer';

  @override
  String get settingsAccountPasswordsMismatch =>
      'Les mots de passe ne correspondent pas';

  @override
  String get settingsAccountPasswordUpdated => 'Mot de passe mis à jour';

  @override
  String settingsAccountPasswordUpdateFailed(Object error) {
    return 'Impossible de mettre à jour le mot de passe : $error';
  }

  @override
  String get settingsAccountCurrentPassword => 'Mot de passe actuel';

  @override
  String get settingsAccountPasswordStepUpHint =>
      'Pour votre sécurité, saisissez votre mot de passe actuel pour le modifier. Inscrit avec Google ou Apple ? Envoyez-vous un lien de réinitialisation pour en définir un.';

  @override
  String get settingsAccountCurrentPasswordRequired =>
      'Saisissez votre mot de passe actuel pour le modifier.';

  @override
  String get settingsAccountCurrentPasswordIncorrect =>
      'Ce mot de passe actuel est incorrect. Si vous n\'avez jamais défini de mot de passe, envoyez-vous plutôt un lien de réinitialisation.';

  @override
  String get settingsAccountSendResetLink =>
      'M\'envoyer un lien de réinitialisation';

  @override
  String get settingsAccountSendingResetLink => 'Envoi…';

  @override
  String get settingsAccountResetLinkSent =>
      'Lien de réinitialisation envoyé. Consultez vos e-mails pour définir un nouveau mot de passe.';

  @override
  String get settingsAccountChangeEmail => 'Changer d\'e-mail';

  @override
  String get settingsAccountNewEmail => 'Nouvel e-mail';

  @override
  String get settingsAccountEmailChangeInvalid =>
      'Saisissez une adresse e-mail valide et différente de l\'actuelle.';

  @override
  String settingsAccountEmailChangePending(Object old, Object newEmail) {
    return 'Confirmation en attente. Vérifiez à la fois votre ancienne boîte de réception ($old) et la nouvelle ($newEmail), et suivez le lien dans chacune pour finaliser le changement. Votre e-mail ne changera pas tant que vous ne l\'aurez pas confirmé depuis les deux.';
  }

  @override
  String settingsAccountEmailChangeFailed(Object error) {
    return 'Impossible de démarrer le changement d\'e-mail : $error';
  }

  @override
  String get settingsAccountDeleteTitle => 'Supprimer le compte ?';

  @override
  String get settingsAccountDeleteBody =>
      'Cela supprime définitivement vos courses, itinéraires et votre profil du serveur, ainsi que vos courses et itinéraires de cet appareil, y compris ceux qui ne sont pas encore envoyés. Les courses qui n\'ont jamais fait partie de ce compte restent sur cet appareil. Cette action est irréversible.';

  @override
  String get settingsAccountDeleteChallengeWord => 'SUPPRIMER';

  @override
  String settingsAccountDeleteChallengeText(String word) {
    return 'Tapez « $word » pour confirmer';
  }

  @override
  String get settingsAccountDelete => 'Supprimer';

  @override
  String get settingsAccountDeleteSignInFirst =>
      'Connectez-vous d\'abord pour supprimer votre compte.';

  @override
  String get settingsAccountDeleted => 'Compte supprimé';

  @override
  String get settingsAccountCoachConsentWithdraw =>
      'Retirer le consentement aux fonctionnalités d\'IA';

  @override
  String get settingsAccountCoachConsentActive =>
      'Empêchez les fonctionnalités d\'IA de Threkir d\'utiliser vos données. Vous pouvez consentir à nouveau à tout moment.';

  @override
  String get settingsAccountCoachConsentWithdrawn =>
      'Consentement aux fonctionnalités d\'IA retiré.';

  @override
  String settingsAccountCoachConsentWithdrawFailed(Object error) {
    return 'Échec du retrait : $error';
  }

  @override
  String get settingsAccountAiConsentUpdateTitle =>
      'Accepter l\'information sur l\'IA mise à jour';

  @override
  String get settingsAccountAiConsentUpdateSubtitle =>
      'L\'information couvre désormais davantage de fonctionnalités. Lisez-la et acceptez-la pour utiliser toutes les fonctionnalités d\'IA qu\'elle décrit.';

  @override
  String get settingsAccountAiConsentGrantTitle =>
      'Consulter l\'information sur l\'IA';

  @override
  String get settingsAccountAiConsentGrantSubtitle =>
      'Les fonctionnalités d\'IA de Threkir demandent votre consentement avant d\'utiliser vos données. Lisez l\'information et acceptez-la ici.';

  @override
  String get settingsAccountAiConsentAccepted =>
      'Information sur l\'IA acceptée.';

  @override
  String settingsAccountDeleteFailed(Object error) {
    return 'Échec de la suppression du compte : $error';
  }

  @override
  String get settingsAccountNoRunsToExport => 'Aucune course à exporter.';

  @override
  String get settingsAccountCsvShareText => 'Run app — export des courses';

  @override
  String settingsAccountCsvExportFailed(Object error) {
    return 'Échec de l\'export CSV : $error';
  }

  @override
  String get settingsAccountCsvReadFailed =>
      'Impossible de lire toutes les courses de votre compte, aucun fichier n\'a donc été créé. Vérifiez votre connexion et réessayez.';

  @override
  String get settingsAccountBackupSignInFirst =>
      'Connectez-vous d\'abord pour sauvegarder vos courses.';

  @override
  String get settingsAccountBackupWorking =>
      'Création de votre sauvegarde. Vous pouvez quitter cet écran, mais gardez l\'application ouverte.';

  @override
  String settingsAccountBackupProgress(int done, int total) {
    return 'Création de votre sauvegarde : $done fichiers GPS sur $total. Vous pouvez quitter cet écran, mais gardez l\'application ouverte.';
  }

  @override
  String get settingsAccountBackupSave =>
      'Enregistrer ou partager la sauvegarde';

  @override
  String get settingsAccountBackupSectionsShort =>
      'Il manque à cette sauvegarde une partie de vos journaux de salle ou de repas. Refaites-la avec une connexion plus stable.';

  @override
  String get settingsAccountBackupShareText => 'Sauvegarde Threkir';

  @override
  String settingsAccountBackupFailed(Object error) {
    return 'Échec de la sauvegarde : $error';
  }

  @override
  String get settingsAccountBackupShareFailed =>
      'Votre sauvegarde a été créée, mais elle n\'a pas pu être enregistrée ni partagée. Gardez l\'application ouverte et réessayez.';

  @override
  String settingsAccountBackupPartial(int count, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return 'Export partiel — $_temp0 sur $total.';
  }

  @override
  String settingsAccountBackupPartialNotice(int count, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'des $total courses',
      one: 'sur $total course',
    );
    return 'Votre dernier export est partiel : il contient $count $_temp0 de votre compte. Rien n\'a été supprimé — relancez l\'export pour réessayer. L\'archive complète du compte indique chaque section incomplète dans son manifest.json.';
  }

  @override
  String settingsAccountBackupTracksPartial(int missing, int total) {
    return 'Il manque $missing des $total fichiers GPS dans la sauvegarde.';
  }

  @override
  String settingsAccountBackupTracksPartialNotice(int missing, int total) {
    return 'Votre dernière sauvegarde n\'a pas pu télécharger $missing des $total fichiers de trace GPS. Toutes les courses sont dans l\'archive ; relancez l\'export pour récupérer les traces. Son manifest.json indique complete: false.';
  }

  @override
  String settingsAccountRestoreIncompleteArchive(int runs) {
    String _temp0 = intl.Intl.pluralLogic(
      runs,
      locale: localeName,
      other: '$runs courses ont été restaurées',
      one: '$runs course a été restaurée',
      zero: 'Aucune course n\'a été restaurée',
    );
    return 'Cette archive se déclarait incomplète. $_temp0 et rien n\'a été écrasé — restaurez depuis une sauvegarde complète pour combler les manques.';
  }

  @override
  String get settingsAccountRestoreUnavailable =>
      'Service de sauvegarde indisponible.';

  @override
  String get settingsAccountRestoreTitle => 'Restaurer depuis la sauvegarde ?';

  @override
  String get settingsAccountRestoreBodyOffline =>
      'Vous n\'êtes pas connecté. Les courses seront restaurées sur cet appareil et synchronisées avec votre compte lors de votre prochaine connexion.';

  @override
  String get settingsAccountRestoreBodyOnline =>
      'Cela ajoute ou écrase les courses et itinéraires dont les ID correspondent à ceux de la sauvegarde. Les courses ou itinéraires absents de la sauvegarde ne seront pas supprimés.';

  @override
  String get settingsAccountRestoreBodyCopy =>
      'Cette sauvegarde vient d\'un autre compte : ses courses et itinéraires sont ajoutés ici comme copies.';

  @override
  String get settingsAccountRestore => 'Restaurer';

  @override
  String get settingsAccountRestoring => 'Restauration…';

  @override
  String settingsAccountRestoreDone(
    int runs,
    int tracks,
    int routes,
    String warnings,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      runs,
      locale: localeName,
      other: '$runs courses',
      one: '$runs course',
      zero: 'aucune course',
    );
    String _temp1 = intl.Intl.pluralLogic(
      tracks,
      locale: localeName,
      other: '$tracks traces',
      one: '$tracks trace',
      zero: 'aucune trace',
    );
    String _temp2 = intl.Intl.pluralLogic(
      routes,
      locale: localeName,
      other: '$routes itinéraires',
      one: '$routes itinéraire',
      zero: 'aucun itinéraire',
    );
    return 'Restauration : $_temp0 · $_temp1 · $_temp2$warnings';
  }

  @override
  String settingsAccountRestoreWarningsSuffix(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count avertissements',
      one: '$count avertissement',
    );
    return ' · $_temp0';
  }

  @override
  String settingsAccountRestoreFailed(Object error) {
    return 'Échec de la restauration : $error';
  }

  @override
  String get settingsAccountOfflineMode => 'Mode hors ligne';

  @override
  String get settingsAccountSignedInSync =>
      'Connecté — les courses se synchroniseront';

  @override
  String get settingsAccountSignInToSync =>
      'Connectez-vous pour synchroniser vos courses sur tous vos appareils';

  @override
  String get settingsAccountSignOut => 'Se déconnecter';

  @override
  String get settingsAccountSignIn => 'Se connecter';

  @override
  String get settingsAccountAvatar => 'Photo de profil';

  @override
  String get settingsAccountAvatarHint =>
      'JPEG, PNG ou WebP. Vous pouvez la recadrer et la faire pivoter avant d\'enregistrer.';

  @override
  String get settingsAccountAvatarRemove => 'Supprimer la photo';

  @override
  String get settingsAccountAvatarRemoveTitle =>
      'Supprimer la photo de profil ?';

  @override
  String get settingsAccountAvatarRemoveConfirm =>
      'Cela supprime votre photo de profil actuelle. Vous pouvez en importer une nouvelle à tout moment.';

  @override
  String get settingsAccountAvatarSaved => 'Photo de profil mise à jour.';

  @override
  String get settingsAccountAvatarRemoved => 'Photo de profil supprimée.';

  @override
  String get settingsAccountAvatarUnsupported =>
      'Image non prise en charge — choisissez JPEG, PNG ou WebP.';

  @override
  String settingsAccountAvatarFailed(Object error) {
    return 'Impossible de mettre à jour la photo : $error';
  }

  @override
  String get guidedRunsTitle => 'Courses guidées';

  @override
  String get privacyZonesTitle => 'Zones de confidentialité';

  @override
  String get privacyZonesSubtitle =>
      'Masque le début/la fin des traces publiques près de chez vous';

  @override
  String get settingsAccountSendErrorReports =>
      'Envoyer des rapports d\'erreur';

  @override
  String get settingsAccountSendErrorReportsSubtitle =>
      'Données anonymisées de plantage et d\'erreur vers Sentry (USA). Désactivez pour retirer votre consentement. Appliqué au prochain lancement.';

  @override
  String get settingsAccountDisplayName => 'Nom affiché';

  @override
  String get settingsAccountDisplayNameHint =>
      'Le nom que voient les autres coureurs. Laissez vide pour utiliser « Runner ».';

  @override
  String get settingsAccountDisplayNameUnset =>
      'Non défini — vous apparaissez comme « Runner »';

  @override
  String get settingsAccountDisplayNameUpdated => 'Nom affiché mis à jour';

  @override
  String get settingsAccountDisplayNameUpdateFailed =>
      'Échec de la mise à jour du nom affiché. Réessayez.';

  @override
  String get settingsAccountProfileLoadFailed =>
      'Impossible de charger votre profil : vous ne pouvez pas encore modifier votre photo ni votre nom affiché.';

  @override
  String get settingsAccountErrorReportingEnabled =>
      'Rapports d\'erreur activés — redémarrez l\'app pour appliquer le changement.';

  @override
  String get settingsAccountErrorReportingDisabled =>
      'Rapports d\'erreur désactivés — redémarrez l\'app pour appliquer le changement.';

  @override
  String get settingsAccountImport => 'Importer depuis une autre app';

  @override
  String get settingsAccountSectionData => 'Vos données';

  @override
  String get settingsAccountImportRuns => 'Importer des courses';

  @override
  String get settingsAccountImportRunsSubtitle =>
      'Depuis Strava, Garmin ou une copie enregistrée';

  @override
  String get settingsAccountDownloadMyData => 'Télécharger mes données';

  @override
  String get settingsAccountDownloadMyDataSubtitle =>
      'Exportez tout, ou seulement la liste de vos courses';

  @override
  String get recentlyDeletedTitle => 'Supprimés récemment';

  @override
  String get recentlyDeletedSubtitle =>
      'Restaurer un élément ou le supprimer définitivement';

  @override
  String get recentlyDeletedIntro =>
      'Vous pouvez restaurer tout ce qui figure ici jusqu\'à la fin du délai. Ensuite, la suppression est définitive.';

  @override
  String get recentlyDeletedEmptyTitle => 'Rien ici';

  @override
  String get recentlyDeletedEmptyBody =>
      'Les éléments que vous pouvez encore restaurer restent ici 28 jours après leur suppression.';

  @override
  String get recentlyDeletedKindFood => 'Entrée alimentaire';

  @override
  String get recentlyDeletedKindWorkout => 'Séance de gym';

  @override
  String get recentlyDeletedKindRoutine => 'Routine de gym';

  @override
  String get recentlyDeletedKindSessionPlan => 'Plan de séance';

  @override
  String get recentlyDeletedKindRun => 'Course';

  @override
  String get recentlyDeletedKindSavedMeal => 'Repas enregistré';

  @override
  String get recentlyDeletedKindRecipe => 'Recette';

  @override
  String recentlyDeletedOn(String date) {
    return 'Supprimé le $date';
  }

  @override
  String recentlyDeletedDaysLeft(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours restants',
      one: '$days jour restant',
      zero: 'Moins d\'un jour restant',
    );
    return '$_temp0';
  }

  @override
  String get recentlyDeletedGoneOnStrava =>
      'Cette course a été supprimée sur Strava. Elle sera donc effacée définitivement sous 2 jours, même si vous la restaurez.';

  @override
  String get recentlyDeletedRestore => 'Restaurer';

  @override
  String get recentlyDeletedRestoring => 'Restauration…';

  @override
  String recentlyDeletedRestoreLabel(String name) {
    return 'Restaurer $name';
  }

  @override
  String get recentlyDeletedForGood => 'Supprimer définitivement';

  @override
  String recentlyDeletedForGoodLabel(String name) {
    return 'Supprimer définitivement $name';
  }

  @override
  String recentlyDeletedConfirmTitle(String name) {
    return 'Supprimer définitivement $name ?';
  }

  @override
  String get recentlyDeletedConfirmBody =>
      'Vous ne pourrez plus récupérer cet élément.';

  @override
  String recentlyDeletedRestored(String name) {
    return 'Restauration effectuée : $name.';
  }

  @override
  String recentlyDeletedAlreadyRestored(String name) {
    return 'Déjà restauré : $name.';
  }

  @override
  String recentlyDeletedRestoredNotShown(String name) {
    return '$name : restauration effectuée dans votre compte, mais ce téléphone n\'a pas pu charger l\'élément. Actualisez la page correspondante.';
  }

  @override
  String recentlyDeletedRestoreGone(String name) {
    return 'Impossible de restaurer $name. Cet élément n\'est plus dans Supprimés récemment.';
  }

  @override
  String recentlyDeletedConflict(String name) {
    return 'Impossible de restaurer $name : un élément ajouté plus tard a pris sa place. Il reste ici jusqu\'à la fin du délai.';
  }

  @override
  String recentlyDeletedRestoreFailed(String name) {
    return 'Impossible de restaurer $name. Veuillez réessayer.';
  }

  @override
  String recentlyDeletedDeletedForGood(String name) {
    return 'Suppression définitive effectuée : $name.';
  }

  @override
  String recentlyDeletedAlreadyGone(String name) {
    return '$name n\'est plus dans Supprimés récemment. L\'élément a peut-être été restauré ou supprimé sur un autre appareil.';
  }

  @override
  String recentlyDeletedDeleteFailed(String name) {
    return 'Impossible de supprimer $name. Veuillez réessayer.';
  }

  @override
  String get recentlyDeletedLoadFailed =>
      'Impossible de charger vos éléments supprimés récemment.';

  @override
  String get recentlyDeletedLoadMoreFailed => 'Impossible d\'en charger plus.';

  @override
  String get recentlyDeletedOff =>
      'Supprimés récemment n\'est pas disponible pour le moment.';

  @override
  String get waitingTitle => 'En attente de votre réponse';

  @override
  String get waitingIntro =>
      'Quand une app connectée veut modifier quelque chose que vous avez enregistré, c\'est vous qui décidez ici.';

  @override
  String get waitingSubtitle =>
      'Approuver ou annuler ce que modifient les apps connectées';

  @override
  String waitingCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count modifications attendent votre réponse',
      one: '$count modification attend votre réponse',
    );
    return '$_temp0';
  }

  @override
  String get waitingHomeHint =>
      'Rien ne change tant que vous n\'avez pas approuvé.';

  @override
  String get waitingEmptyTitle => 'Rien n\'attend votre réponse';

  @override
  String get waitingEmptyBody =>
      'Si une app connectée veut modifier ou supprimer quelque chose que vous avez enregistré, cela s\'affiche d\'abord ici.';

  @override
  String get waitingAskedHeading => 'Réponse attendue';

  @override
  String get waitingDoneHeading => 'Déjà modifié';

  @override
  String get waitingKindOther => 'Un élément que vous avez enregistré';

  @override
  String get waitingKindSavedMeal => 'Repas enregistré';

  @override
  String get waitingKindRecipe => 'Recette';

  @override
  String get waitingKindSetting => 'Réglage';

  @override
  String get waitingSettingDefault => 'Valeur par défaut de l\'app';

  @override
  String get waitingSettingDistanceUnit => 'Unité de distance';

  @override
  String get waitingSettingPaceFormat => 'Format d\'allure';

  @override
  String waitingKindDate(String kind, String date) {
    return '$kind, $date';
  }

  @override
  String waitingAsksEdit(String app) {
    return '$app veut modifier cet élément.';
  }

  @override
  String get waitingAsksEditRemoved =>
      'Une app que vous avez retirée veut modifier cet élément.';

  @override
  String waitingAsksDelete(String app) {
    return '$app veut supprimer cet élément.';
  }

  @override
  String get waitingAsksDeleteRemoved =>
      'Une app que vous avez retirée veut supprimer cet élément.';

  @override
  String waitingChangedBy(String app) {
    return 'Modifié par $app';
  }

  @override
  String get waitingChangedByRemoved =>
      'Modifié par une app que vous avez retirée';

  @override
  String waitingDeletedBy(String app) {
    return 'Supprimé par $app';
  }

  @override
  String get waitingDeletedByRemoved =>
      'Supprimé par une app que vous avez retirée';

  @override
  String get waitingApprovedInChat => 'Vous avez dit oui dans la conversation.';

  @override
  String get waitingNow => 'Actuel';

  @override
  String get waitingNew => 'Nouveau';

  @override
  String get waitingBefore => 'Avant';

  @override
  String get waitingNone => 'Rien';

  @override
  String get waitingRemoved => 'Retiré';

  @override
  String get waitingNoChange => 'Aucun changement';

  @override
  String get waitingYes => 'Oui';

  @override
  String get waitingNo => 'Non';

  @override
  String get waitingEmptySet => 'Rien de saisi';

  @override
  String waitingProtein(String n) {
    return '$n g de protéines';
  }

  @override
  String waitingCarbs(String n) {
    return '$n g de glucides';
  }

  @override
  String waitingFat(String n) {
    return '$n g de lipides';
  }

  @override
  String waitingReps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count rép.',
      one: '$count rép.',
    );
    return '$_temp0';
  }

  @override
  String get waitingFieldName => 'Nom';

  @override
  String get waitingFieldStart => 'Date et heure';

  @override
  String get waitingFieldLength => 'Durée';

  @override
  String get waitingFieldNotes => 'Notes';

  @override
  String get waitingFieldComments => 'Commentaires';

  @override
  String get waitingFieldKudos => 'Kudos';

  @override
  String get waitingFieldExercises => 'Exercices';

  @override
  String get waitingFieldSets => 'Séries';

  @override
  String waitingFieldSet(String exercise, int n) {
    return '$exercise, série $n';
  }

  @override
  String get waitingFieldServings => 'Portions obtenues';

  @override
  String get waitingFieldPerServing => 'Une portion';

  @override
  String get waitingFieldWater => 'Total du jour';

  @override
  String get waitingFieldOrder => 'Ordre des exercices';

  @override
  String get waitingFieldTempo => 'Tempo';

  @override
  String get waitingFieldFoodOrder => 'Ordre des aliments';

  @override
  String get waitingFieldOther => 'Autre détail';

  @override
  String get waitingFieldWorkoutsKept => 'Entraînements enregistrés conservés';

  @override
  String get waitingPartial =>
      'Une partie de cette modification ne peut pas être affichée ici.';

  @override
  String get waitingTrashNote =>
      'Si vous approuvez, l\'élément va dans Supprimés récemment, où vous pouvez le restaurer pendant 28 jours.';

  @override
  String get waitingKindPlan => 'Plan d\'entraînement';

  @override
  String waitingAsksEnd(String app) {
    return '$app veut mettre fin à ce plan.';
  }

  @override
  String get waitingAsksEndRemoved =>
      'Une app que vous avez retirée veut mettre fin à ce plan.';

  @override
  String waitingPlanDates(String start, String end) {
    return 'Il va du $start au $end.';
  }

  @override
  String get waitingPlanEndCompleted =>
      'Si vous approuvez, il est classé comme terminé.';

  @override
  String get waitingPlanEndAbandoned =>
      'Si vous approuvez, il prend fin comme abandonné. Cela veut dire que vous n\'irez pas au bout.';

  @override
  String get waitingPlanEndNoUndo =>
      'Cette action est définitive. Vos semaines, vos séances et vos courses sont conservées, mais le plan est fini.';

  @override
  String waitingPlanEndConfirmTitle(String name) {
    return 'Mettre fin à « $name » ?';
  }

  @override
  String get waitingPlanEndConfirm => 'Mettre fin au plan';

  @override
  String waitingAppliedEnd(String name) {
    return '$name a pris fin. Cette action est définitive.';
  }

  @override
  String waitingAnswerBy(String when) {
    return 'Sans réponse de votre part avant le $when, rien ne change.';
  }

  @override
  String waitingUndoUntil(String when) {
    return 'Vous pouvez annuler jusqu\'au $when.';
  }

  @override
  String get waitingApprove => 'Approuver';

  @override
  String get waitingRefuse => 'Refuser';

  @override
  String get waitingUndo => 'Annuler la modification';

  @override
  String get waitingSending => 'Envoi…';

  @override
  String waitingApplied(String name) {
    return 'Modification effectuée : $name. Vous pouvez l\'annuler ici.';
  }

  @override
  String waitingAppliedDelete(String name) {
    return 'Suppression effectuée : $name. Vous pouvez l\'annuler ici.';
  }

  @override
  String waitingRefused(String name) {
    return 'Aucun changement : $name.';
  }

  @override
  String waitingStale(String name) {
    return 'Quelque chose a changé après la demande de l\'app, donc $name reste tel quel.';
  }

  @override
  String waitingExpired(String name) {
    return 'Le délai de réponse est écoulé, donc rien n\'a changé : $name.';
  }

  @override
  String get waitingGone =>
      'Cette demande n\'est plus en attente. Vous y avez peut-être répondu sur un autre appareil.';

  @override
  String waitingUnsent(String name) {
    return '$name a une modification sur ce téléphone qui n\'est pas encore dans votre compte. Réessayez après la synchronisation.';
  }

  @override
  String get waitingAnswerFailed =>
      'Impossible de confirmer votre réponse. Veuillez réessayer.';

  @override
  String waitingUndone(String name) {
    return 'Retour à l\'état précédent : $name.';
  }

  @override
  String waitingUndoStale(String name) {
    return 'Quelque chose a changé depuis, donc $name ne peut pas être rétabli pour l\'instant.';
  }

  @override
  String waitingUndoExpired(String name) {
    return 'Le délai d\'annulation est écoulé, donc rien n\'a changé : $name.';
  }

  @override
  String get waitingUndoGone =>
      'Il n\'est plus possible d\'annuler. Vous l\'avez peut-être déjà fait sur un autre appareil.';

  @override
  String get waitingUndoFailed =>
      'Impossible de confirmer l\'annulation. Veuillez réessayer.';

  @override
  String get waitingUnsure =>
      'Impossible de confirmer. Cette liste montre la situation actuelle.';

  @override
  String waitingNotOnPhone(String name) {
    return '$name est à jour dans votre compte, mais ce téléphone n\'a pas pu le charger. Tirez Aujourd\'hui vers le bas pour actualiser.';
  }

  @override
  String get waitingLoadFailed =>
      'Impossible de charger ce qui attend votre réponse.';

  @override
  String get waitingOff => 'Cette page n\'est pas disponible pour le moment.';

  @override
  String get recentlyDeletedChoice =>
      'L\'élément va dans Supprimés récemment, où vous pouvez le restaurer pendant 28 jours. « Supprimer définitivement » l\'efface tout de suite, et vous ne pourrez plus le récupérer.';

  @override
  String get recentlyDeletedChoiceMany =>
      'Elles vont dans Supprimés récemment, où vous pouvez les restaurer pendant 28 jours. « Supprimer définitivement » les efface tout de suite, et vous ne pourrez plus les récupérer.';

  @override
  String recentlyDeletedRunsNeverSent(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses n\'ont jamais été envoyées et ne pourront donc pas être restaurées.',
      one:
          '$count course n\'a jamais été envoyée et ne pourra donc pas être restaurée.',
    );
    return '$_temp0';
  }

  @override
  String get recentlyDeletedRunBody =>
      'Cela supprime la course avec sa carte et ses photos.';

  @override
  String get recentlyDeletedRunsBody =>
      'Cela supprime les courses avec leurs cartes et leurs photos.';

  @override
  String recentlyDeletedRunsMoved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses supprimées. Vous pouvez les restaurer pendant 28 jours.',
      one:
          '$count course supprimée. Vous pouvez la restaurer pendant 28 jours.',
    );
    return '$_temp0';
  }

  @override
  String get recentlyDeletedRunInUse =>
      'Impossible de supprimer cette course pour le moment. Elle est encore en cours d\'enregistrement, ou sa collecte a reçu des dons.';

  @override
  String recentlyDeletedRunsInUse(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses ont été conservées, car elles sont encore en cours d\'enregistrement ou leurs collectes ont reçu des dons.',
      one:
          '$count course a été conservée, car elle est encore en cours d\'enregistrement ou sa collecte a reçu des dons.',
    );
    return '$_temp0';
  }

  @override
  String recentlyDeletedRunsNotAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses n\'ont pas été ajoutées, car vous les avez supprimées. Vous pouvez les restaurer depuis Supprimés récemment.',
      one:
          '$count course n\'a pas été ajoutée, car vous l\'avez supprimée. Vous pouvez la restaurer depuis Supprimés récemment.',
    );
    return '$_temp0';
  }

  @override
  String restoreGoneOnStrava(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses ont été supprimées sur Strava, elles n\'ont donc pas été restaurées.',
      one:
          '$count course a été supprimée sur Strava, elle n\'a donc pas été restaurée.',
    );
    return '$_temp0';
  }

  @override
  String recentlyDeletedMoved(String name) {
    return 'Supprimé : $name. Vous pouvez restaurer cet élément pendant 28 jours.';
  }

  @override
  String get deleteAfterSignOut =>
      'Vous avez été déconnecté, rien n\'a donc été supprimé.';

  @override
  String get accountChangedNotSaved =>
      'Le compte connecté a changé, ceci n\'a donc pas été enregistré.';

  @override
  String recentlyDeletedNotDeleted(String name) {
    return '$name est de retour. Impossible de déplacer cet élément vers Supprimés récemment : il n\'a donc pas été supprimé.';
  }

  @override
  String recentlyDeletedRunsNotDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses sont de retour. Impossible de les déplacer vers Supprimés récemment : elles n\'ont donc pas été supprimées.',
      one:
          '$count course est de retour. Impossible de la déplacer vers Supprimés récemment : elle n\'a donc pas été supprimée.',
    );
    return '$_temp0';
  }

  @override
  String get dataDownloadTitle => 'Télécharger mes données';

  @override
  String get dataDownloadSubtitle =>
      'Une copie de ce que Threkir conserve à votre sujet.';

  @override
  String get dataDownloadEverything => 'Tout';

  @override
  String get dataDownloadEverythingHint =>
      'Un zip : la liste de vos courses, des fichiers pour d\'autres applis de course et une copie complète à restaurer.';

  @override
  String get dataDownloadList => 'La liste de mes courses';

  @override
  String get dataDownloadListHint =>
      'Un fichier de tableur, dans vos unités et à votre heure locale. En l\'important, vous retrouvez la date, la distance, le temps, le titre, le type et le dénivelé de chaque course, mais pas les cartes.';

  @override
  String get dataDownloadDownload => 'Télécharger';

  @override
  String get dataDownloadGettingReadyUncounted =>
      'Préparation de votre téléchargement';

  @override
  String get dataDownloadGettingReadyHint =>
      'Vous pouvez fermer Threkir. Nous vous préviendrons quand ce sera prêt.';

  @override
  String get dataDownloadReady => 'Votre téléchargement est prêt';

  @override
  String get dataDownloadShare => 'Partager';

  @override
  String get dataDownloadInsideHeading => 'Ce qu\'il contient';

  @override
  String get dataDownloadInsideStart =>
      'Une page « commencer ici » qui explique le reste';

  @override
  String get dataDownloadInsideList =>
      'La liste de vos courses, pour un tableur';

  @override
  String get dataDownloadInsideGpx =>
      'Des fichiers pour d\'autres applis de course';

  @override
  String get dataDownloadInsideCopy =>
      'Une copie complète à restaurer dans Threkir';

  @override
  String get dataDownloadStravaStep1 => 'Décompressez le téléchargement.';

  @override
  String get dataDownloadStravaStep2 =>
      'Sur strava.com, choisissez Importer une activité, puis Fichier.';

  @override
  String get dataDownloadFailed =>
      'Votre téléchargement n\'a pas pu être créé. Rien n\'a changé dans votre compte.';

  @override
  String get dataDownloadTryAgain => 'Réessayer';

  @override
  String get dataDownloadMakeNew => 'En créer un nouveau';

  @override
  String get dataDownloadOtherFormats => 'Autres formats';

  @override
  String dataDownloadSize(String size) {
    return 'Taille : $size';
  }

  @override
  String dataDownloadKeptUntil(String date) {
    return 'Conservé jusqu\'au $date';
  }

  @override
  String dataDownloadGettingReady(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return 'Préparation de $_temp0';
  }

  @override
  String dataDownloadStravaStep3(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fichiers',
      one: '$count fichier',
    );
    return 'Sélectionnez jusqu\'à $_temp0 du dossier gpx, puis les suivants, jusqu\'au dernier.';
  }

  @override
  String get dataDownloadSavePhone => 'Enregistrer sur mon téléphone';

  @override
  String get dataDownloadSaved => 'Enregistré.';

  @override
  String get settingsAccountSectionSignIn => 'Connexion';

  @override
  String get settingsAccountImportSubtitle =>
      'Export Strava, app de santé, CSV ou sauvegarde';

  @override
  String get settingsAccountAccountExport => 'Export du compte';

  @override
  String get settingsAccountAccountExportSubtitle =>
      'Tout ce que contient votre compte : courses, itinéraires, messages, commandes, intégrations, contacts d\'urgence. Créé sur notre serveur ; vous pouvez fermer l\'appli pendant ce temps.';

  @override
  String get settingsAccountExportQueued =>
      'Votre export est en cours de création. Vous pouvez fermer l\'appli — revenez ici pour le télécharger.';

  @override
  String get settingsAccountExportBuildingNotice =>
      'Votre export de compte est en cours de création. Vous pouvez fermer l\'appli ; il continue sans vous.';

  @override
  String get settingsAccountExportReadyNotice =>
      'Votre export de compte est prêt.';

  @override
  String settingsAccountExportReadyDated(String date) {
    return 'Votre export de compte du $date est prêt.';
  }

  @override
  String get settingsAccountExportDownload => 'Télécharger et partager';

  @override
  String get settingsAccountExportFresh => 'En créer un nouveau';

  @override
  String get settingsAccountExportFailedNotice =>
      'Votre dernier export de compte n\'a pas pu être créé. Rien n\'a été supprimé. Demandez-en un autre.';

  @override
  String get settingsAccountExportTooLargeNotice =>
      'Votre dernier export était trop volumineux pour être stocké, il n\'a donc pas été créé. La sauvegarde complète contient toujours chaque course avec sa trace GPS.';

  @override
  String get settingsAccountExportMissingFilesNotice =>
      'Votre dernier export contient toutes les courses, mais certains fichiers n\'ont pas pu être lus. La liste se trouve dans manifest.json dans le zip.';

  @override
  String get settingsAccountExportStalledNotice =>
      'Votre dernier export de compte ne répond plus. Rien n\'a été supprimé — demandez-en un autre.';

  @override
  String get settingsAccountExportExpiredNotice =>
      'Votre dernier export de compte a expiré. Les exports sont supprimés au bout de 7 jours — demandez-en un autre.';

  @override
  String get settingsAccountExportStatusUnavailable =>
      'Impossible de joindre le service d\'export pour vérifier l\'état. Il est peut-être encore en cours.';

  @override
  String get settingsAccountExportUnavailable =>
      'Le service d\'export du compte n\'est pas configuré dans cette version. La sauvegarde complète ci-dessous est créée sur cet appareil et n\'inclut pas les données de votre compte.';

  @override
  String settingsAccountExportUnsyncedWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses ne sont pas encore synchronisées. L\'export du compte est créé sur le serveur, il ne les inclura donc pas — utilisez la sauvegarde complète pour les conserver.',
      one:
          '$count course n\'est pas encore synchronisée. L\'export du compte est créé sur le serveur, il ne l\'inclura donc pas — utilisez la sauvegarde complète pour la conserver.',
    );
    return '$_temp0';
  }

  @override
  String settingsAccountExportRateLimited(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes minutes',
      one: '$minutes minute',
    );
    return 'Vous avez utilisé les exports de cette heure. Réessayez dans $_temp0.';
  }

  @override
  String get settingsAccountBackupOnDeviceNotice =>
      'Votre dernière sauvegarde complète a été créée sur cet appareil. Elle contient vos courses, itinéraires, votre profil, vos préférences et vos journaux de salle et de repas — mais pas les données de votre compte. Choisissez Tout ci-dessus pour la copie complète.';

  @override
  String settingsAccountExportRequestFailed(String error) {
    return 'Impossible de demander votre export : $error';
  }

  @override
  String settingsAccountExportDownloadFailed(String error) {
    return 'Impossible de télécharger votre export : $error';
  }

  @override
  String settingsAccountExportReadyBanner(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return 'Votre export de compte est prêt — $_temp0.';
  }

  @override
  String get settingsAccountFullBackup => 'Sauvegarde complète';

  @override
  String get settingsAccountFullBackupSubtitle =>
      'Chaque course avec sa trace GPS, plus les itinéraires, les journaux de salle et de repas, le profil et les préférences. Restaurable sur le web, Android ou iPhone.';

  @override
  String get settingsAccountExportCsv => 'Exporter les courses en CSV';

  @override
  String get settingsAccountExportCsvSubtitle =>
      'Chaque course sur une ligne, pour un tableur : date, distance, temps, titre, type, dénivelé. Sans tracés GPS.';

  @override
  String get settingsAccountRestoreTile => 'Restaurer depuis une sauvegarde';

  @override
  String get settingsAccountRestoreTileSubtitle =>
      'Choisissez une sauvegarde .zip enregistrée précédemment.';

  @override
  String get settingsAccountDeleteAccount => 'Supprimer le compte';

  @override
  String get settingsAccountDeleteAccountSubtitle =>
      'Supprime définitivement les données serveur';

  @override
  String get integrationsTitle => 'Intégrations';

  @override
  String get integrationsSectionServices => 'Services';

  @override
  String get integrationsSectionSensors => 'Appareils';

  @override
  String get integrationsJustNow => 'à l\'instant';

  @override
  String integrationsMinutesAgo(int minutes) {
    return 'il y a $minutes min';
  }

  @override
  String integrationsHoursAgo(int hours) {
    return 'il y a $hours h';
  }

  @override
  String integrationsDaysAgo(int days) {
    return 'il y a $days j';
  }

  @override
  String integrationsWeeksAgo(int weeks) {
    return 'il y a $weeks sem';
  }

  @override
  String integrationsCouldNotOpen(Object error) {
    return 'Impossible d\'ouvrir : $error';
  }

  @override
  String get integrationsStravaBrowserHint =>
      'Terminez la connexion Strava dans votre navigateur, puis revenez ici et tirez pour actualiser.';

  @override
  String get integrationsStravaCancelled => 'Connexion Strava annulée.';

  @override
  String integrationsStravaSignInFailed(Object error) {
    return 'Échec de la connexion Strava : $error';
  }

  @override
  String get integrationsStravaCsrfMismatch =>
      'La connexion Strava n\'a pas pu être vérifiée. Réessayez de vous connecter.';

  @override
  String integrationsStravaConnectFailed(String error) {
    return 'Échec de la connexion à Strava : $error';
  }

  @override
  String get integrationsStravaErrNotConfigured =>
      'Strava n\'est pas encore configuré sur ce serveur.';

  @override
  String get integrationsStravaErrMissingScope =>
      'Strava n\'a pas partagé toutes vos activités. Reconnectez-vous en laissant toutes les autorisations cochées.';

  @override
  String get integrationsStravaErrAlreadyLinked =>
      'Ce compte Strava est déjà connecté à un autre compte. Déconnectez-le d\'abord de cet autre compte, ou connectez un autre compte Strava.';

  @override
  String get integrationsStravaErrCodeRejected =>
      'Strava n\'a pas accepté la connexion. Réessayez de vous connecter.';

  @override
  String get integrationsStravaErrReconnect =>
      'Strava n\'accepte plus cette connexion. Déconnectez Strava, puis connectez-le à nouveau.';

  @override
  String get integrationsStravaErrUnavailable =>
      'Strava est injoignable pour le moment. Votre connexion Strava fonctionne, il n\'y a rien à reconnecter. Réessayez un peu plus tard.';

  @override
  String get integrationsStravaConnected => 'Strava connecté.';

  @override
  String integrationsSyncResult(int imported, int skipped) {
    return 'Synchronisé. $imported nouvelles, $skipped déjà présentes.';
  }

  @override
  String integrationsSyncPartial(int imported, int skipped) {
    return 'La synchro s\'est arrêtée avant la fin. $imported nouvelles, $skipped déjà présentes : certaines activités n\'ont pas été récupérées. Relancez la synchro pour terminer.';
  }

  @override
  String integrationsSyncPartialRateLimited(
    int imported,
    int skipped,
    String wait,
  ) {
    return 'Strava limite les requêtes, la synchro s\'est donc arrêtée avant la fin. $imported nouvelles, $skipped déjà présentes. Réessayez dans $wait.';
  }

  @override
  String integrationsStravaWaitMinutes(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n minutes',
      one: '$n minute',
    );
    return 'environ $_temp0';
  }

  @override
  String integrationsStravaWaitHours(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n heures',
      one: '$n heure',
    );
    return 'environ $_temp0';
  }

  @override
  String get integrationsStravaWaitUnknown => 'un moment';

  @override
  String integrationsSyncResultWithFailed(
    int imported,
    int skipped,
    int failed,
  ) {
    return 'Synchronisé. $imported nouvelles, $skipped déjà présentes, $failed échouées.';
  }

  @override
  String integrationsStravaConnectedPartial(int imported, int skipped) {
    return 'Strava connecté, mais le premier import s\'est arrêté avant la fin. $imported importées, $skipped déjà présentes : relancez la synchro pour terminer.';
  }

  @override
  String integrationsStravaConnectedPartialRateLimited(
    int imported,
    int skipped,
    String wait,
  ) {
    return 'Strava connecté, mais Strava limite les requêtes : le premier import s\'est arrêté avant la fin. $imported importées, $skipped déjà présentes. Relancez la synchro dans $wait.';
  }

  @override
  String integrationsSyncFailed(Object error) {
    return 'Échec de la synchronisation : $error';
  }

  @override
  String get integrationsStravaDisconnectTitle => 'Déconnecter Strava ?';

  @override
  String get integrationsStravaDisconnectBody =>
      'Les activités futures ne seront plus synchronisées automatiquement. Les courses déjà importées restent dans votre historique.';

  @override
  String get integrationsCancel => 'Annuler';

  @override
  String get integrationsDisconnect => 'Déconnecter';

  @override
  String get integrationsStravaDisconnected => 'Strava déconnecté.';

  @override
  String integrationsDisconnectFailed(Object error) {
    return 'Échec de la déconnexion : $error';
  }

  @override
  String get integrationsStravaErrDisconnectUnfinished =>
      'Strava est toujours connecté ici. Réessayez de le déconnecter.';

  @override
  String get integrationsStravaGrantTitle => 'Vérifiez votre compte Strava';

  @override
  String get integrationsStravaGrantBody =>
      'Strava est déconnecté ici et la synchronisation est arrêtée, mais Strava n\'a pas confirmé la suppression de notre accès. Threkir figure peut-être encore dans votre compte Strava. Pour l\'en retirer, ouvrez strava.com/settings/apps et révoquez l\'accès de Threkir.';

  @override
  String get integrationsStravaGrantOpen => 'Ouvrir Strava';

  @override
  String get integrationsParkrunFieldLabel => 'Numéro d\'athlète';

  @override
  String get parkrunBarcodeTitle => 'Code-barres parkrun';

  @override
  String get parkrunBarcodeTileSubtitle =>
      'À présenter à l\'arrivée, même hors ligne.';

  @override
  String parkrunBarcodeSemantics(String number) {
    return 'Code-barres parkrun du numéro d\'athlète $number';
  }

  @override
  String get parkrunBarcodeHint =>
      'Présentez-le à l\'arrivée pour qu\'il soit scanné avec votre jeton d\'arrivée.';

  @override
  String get parkrunBarcodePaperNote =>
      'parkrun n\'accepte pas officiellement les codes-barres sur écran : emportez une version imprimée au cas où un scanner ne lirait pas celui-ci.';

  @override
  String get parkrunBarcodeEmpty =>
      'Ajoutez votre numéro d\'athlète parkrun pour afficher votre code-barres ici.';

  @override
  String get parkrunBarcodeInvalid =>
      'Le numéro d\'athlète enregistré n\'est pas au format parkrun (A suivi de chiffres) et ne peut donc pas être affiché en code-barres.';

  @override
  String get parkrunBarcodeAdd => 'Ajouter un numéro d\'athlète';

  @override
  String get parkrunBarcodeEdit => 'Modifier le numéro d\'athlète';

  @override
  String get parkrunBarcodeSave => 'Enregistrer';

  @override
  String parkrunBarcodeSaveFailed(String error) {
    return 'Impossible d\'enregistrer votre numéro d\'athlète : $error';
  }

  @override
  String get parkrunBarcodeFieldInvalid =>
      'Saisissez A suivi de chiffres, par exemple A123456.';

  @override
  String get parkrunBarcodeLoadFailed =>
      'Impossible de charger votre numéro d\'athlète. Vérifiez votre connexion et réessayez.';

  @override
  String get parkrunBarcodeRetry => 'Réessayer';

  @override
  String get parkrunBarcodeOfflineCopy =>
      'Affichage de la copie enregistrée sur ce téléphone.';

  @override
  String integrationsImportPartial(int n) {
    return 'Tous les résultats n\'ont pas pu être lus. Importés : $n.';
  }

  @override
  String get integrationsImportTruncated =>
      'La liste des résultats était trop longue pour être lue jusqu\'au bout, votre résultat n\'a donc pas pu être confirmé. Saisissez-le manuellement.';

  @override
  String get integrationsStravaName => 'Strava';

  @override
  String integrationsStravaEnded(String date) {
    return 'Votre connexion à Strava a pris fin le $date : les nouvelles courses n\'arrivent plus ici. Connectez Strava à nouveau pour les recevoir.';
  }

  @override
  String integrationsStravaEndedElsewhere(String date) {
    return 'Les nouvelles courses n\'arrivent plus ici depuis le $date, car votre compte Strava est connecté à un autre compte Threkir : déconnectez-le d\'abord là-bas si vous voulez les recevoir ici.';
  }

  @override
  String get integrationsStravaFirstImportReach =>
      'La connexion ne récupère que les 90 derniers jours : pour les courses plus anciennes, synchronisez jusqu\'à un an en arrière ou importez votre export Strava.';

  @override
  String get integrationsStravaConnect => 'Connecter';

  @override
  String get integrationsStravaConnectSubtitle =>
      'Connectez-vous pour synchroniser automatiquement les activités';

  @override
  String get integrationsStravaWaitingFirstSync =>
      'Connecté · en attente de la première synchro';

  @override
  String integrationsStravaLastSync(String time) {
    return 'Connecté · dernière synchro $time';
  }

  @override
  String get integrationsStravaSyncHistory =>
      'Synchroniser l\'historique plus ancien…';

  @override
  String get integrationsStravaLookbackTitle => 'Jusqu\'où remonter';

  @override
  String get integrationsStravaLookback90 => '90 derniers jours';

  @override
  String get integrationsStravaLookback180 => '6 derniers mois';

  @override
  String get integrationsStravaLookback365 => 'Dernière année';

  @override
  String get integrationsSyncPartialNoteResumable =>
      'La dernière synchro s\'est arrêtée avant la fin de la période. Une nouvelle synchro reprendra là où elle s\'est arrêtée.';

  @override
  String get integrationsSyncPartialNote =>
      'La dernière synchro s\'est arrêtée avant la fin de la période sans enregistrer de point de reprise. Relancez-la pour réessayer.';

  @override
  String integrationsStravaTracksOwed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses Strava attendent encore leur carte.',
      one: '$count course Strava attend encore sa carte.',
    );
    return '$_temp0 Strava a limité la dernière synchro ; une nouvelle synchro plus tard les récupère.';
  }

  @override
  String get integrationsSyncNow => 'Synchroniser maintenant';

  @override
  String get integrationsSignInTitle =>
      'Connectez-vous pour relier des services';

  @override
  String get integrationsSignInSubtitle =>
      'Strava nécessite un compte pour que les activités synchronisées arrivent dans votre historique.';

  @override
  String get integrationsHealthConnectTitle =>
      'Écrire les courses dans Santé Connect';

  @override
  String get integrationsHealthConnectSubtitle =>
      'Envoie chaque course terminée à Santé Connect pour qu\'elle apparaisse dans Google Fit, Samsung Health, Fitbit et d\'autres.';

  @override
  String get integrationsHealthConnectDenied =>
      'Autorisation Santé Connect non accordée — les courses ne seront pas écrites.';

  @override
  String integrationsHrPairFailed(Object error) {
    return 'Échec de l\'appairage : $error';
  }

  @override
  String get integrationsHrTitle => 'Capteur de fréquence cardiaque';

  @override
  String get integrationsHrChecking => 'Vérification…';

  @override
  String integrationsHrPaired(String name) {
    return 'Appairé : $name';
  }

  @override
  String get integrationsHrNotPaired =>
      'Aucune ceinture appairée — touchez pour scanner';

  @override
  String get integrationsHrForget => 'Oublier';

  @override
  String get integrationsHrForgetConfirm =>
      'Oublier ce capteur cardiaque ? Vous devrez le réappairer pour l\'utiliser pendant une course.';

  @override
  String get integrationsHrScanTitle => 'Rechercher un capteur cardiaque';

  @override
  String get integrationsHrScanHint =>
      'Réveillez votre ceinture / sangle thoracique. Cela prend généralement 3 à 8 secondes.';

  @override
  String get integrationsHrScanEmpty =>
      'Aucune ceinture trouvée. Assurez-vous qu\'elle est à proximité et active.';

  @override
  String integrationsHrRssi(int rssi) {
    return 'RSSI $rssi dBm';
  }

  @override
  String get integrationsTreadmillTitle => 'Tapis de course';

  @override
  String get integrationsTreadmillChecking => 'Vérification…';

  @override
  String integrationsTreadmillPaired(String name) {
    return 'Appairé : $name';
  }

  @override
  String get integrationsTreadmillNotPaired =>
      'Aucun tapis appairé — touchez pour rechercher';

  @override
  String get integrationsTreadmillForget => 'Oublier';

  @override
  String get integrationsTreadmillForgetConfirm =>
      'Oublier ce tapis de course ? Vous devrez le réappairer pour l\'utiliser pendant une course.';

  @override
  String get integrationsTreadmillScanTitle => 'Rechercher un tapis de course';

  @override
  String get integrationsTreadmillScanHint =>
      'Assurez-vous que le Bluetooth du tapis est activé et que le tapis est actif. La recherche prend 3 à 8 secondes.';

  @override
  String get integrationsTreadmillScanEmpty =>
      'Aucun tapis trouvé. Vérifiez qu\'il prend en charge le Bluetooth (FTMS) et qu\'il est à proximité.';

  @override
  String integrationsTreadmillPairFailed(Object error) {
    return 'Échec de l\'appairage : $error';
  }

  @override
  String get proTitle => 'Pro et soutien';

  @override
  String get proSubscribeButton => 'S\'abonner';

  @override
  String get proUpsellAction => 'Voir Pro';

  @override
  String proCouldNotOpen(Object error) {
    return 'Impossible d\'ouvrir : $error';
  }

  @override
  String get proWelcome =>
      'Bienvenue dans Pro ! Récupération de vos avantages…';

  @override
  String get proPurchaseFailed => 'Échec de l\'achat. Réessayez plus tard.';

  @override
  String get proRestoreNeedsSignIn =>
      'La restauration nécessite que vous soyez connecté avec RevenueCat configuré. Gérez votre abonnement sur la page de mise à niveau web à la place.';

  @override
  String get proRestored => 'Votre abonnement Pro a été restauré.';

  @override
  String get proRestoreNone =>
      'Aucun achat actif trouvé sur ce compte de store.';

  @override
  String get proRestoreFailed =>
      'Échec de la restauration. Réessayez plus tard.';

  @override
  String proSubscribeTitle(String price) {
    return 'S\'abonner à Pro — $price/mois';
  }

  @override
  String get proSubscribeSubtitleConfigured =>
      'Renouvellement mensuel automatique jusqu\'à résiliation dans Réglages → Abonnements.';

  @override
  String get proSubscribeSubtitleWeb =>
      'Ouvre le portail d\'abonnement dans votre navigateur. Renouvellement mensuel automatique jusqu\'à résiliation.';

  @override
  String proPlanMonthly(String price) {
    return 'Mensuel — $price/mois';
  }

  @override
  String proPlanAnnual(String price) {
    return 'Annuel — $price/an';
  }

  @override
  String proPlanAnnualSaving(int percent) {
    return '$percent % d\'économie par rapport au paiement mensuel';
  }

  @override
  String proSubscribeTitleAnnual(String price) {
    return 'S\'abonner à Pro — $price/an';
  }

  @override
  String get proSubscribeSubtitleConfiguredAnnual =>
      'Facturé une fois par an. Renouvellement annuel automatique jusqu\'à résiliation dans Réglages → Abonnements.';

  @override
  String proIntroDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count jours',
      one: '1 jour',
    );
    return '$_temp0';
  }

  @override
  String proIntroWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count semaines',
      one: '1 semaine',
    );
    return '$_temp0';
  }

  @override
  String proIntroMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count mois',
      one: '1 mois',
    );
    return '$_temp0';
  }

  @override
  String proIntroYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ans',
      one: '1 an',
    );
    return '$_temp0';
  }

  @override
  String proIntroPerDay(String price) {
    return '$price/jour';
  }

  @override
  String proIntroPerWeek(String price) {
    return '$price/semaine';
  }

  @override
  String proIntroPerMonth(String price) {
    return '$price/mois';
  }

  @override
  String proIntroPerYear(String price) {
    return '$price/an';
  }

  @override
  String proIntroFree(String duration, String renewal) {
    return 'Gratuit pendant $duration, puis $renewal';
  }

  @override
  String proIntroPrice(String price, String duration, String renewal) {
    return '$price pendant $duration, puis $renewal';
  }

  @override
  String get proComingSoonTitle => 'Pro — bientôt disponible';

  @override
  String get proComingSoon =>
      'Pro arrive bientôt : plus de messages par jour au Coach IA et un traitement prioritaire. Vous pouvez tout de même soutenir l\'app ci-dessous.';

  @override
  String get proRegionalNote =>
      'Facturé en dollars américains. La disponibilité dépend de votre pays et de votre moyen de paiement — certaines régions ne peuvent pas être desservies par notre prestataire de paiement.';

  @override
  String get proRestorePurchases => 'Restaurer les achats';

  @override
  String get proRestorePurchasesSubtitle =>
      'Relie les achats d\'une installation précédente ou d\'un autre appareil';

  @override
  String get proManageSubscription => 'Gérer l\'abonnement';

  @override
  String get proManageSubscriptionSubtitle =>
      'Résilier, changer de formule ou mettre à jour le moyen de paiement';

  @override
  String get proActiveTitle => 'Votre abonnement Pro est actif';

  @override
  String get proActivePlanMonthly => 'Formule mensuelle';

  @override
  String get proActivePlanAnnual => 'Formule annuelle';

  @override
  String proActiveRenews(String date) {
    return 'Renouvellement le $date';
  }

  @override
  String proActiveEnds(String date) {
    return 'Prend fin le $date, sans renouvellement';
  }

  @override
  String get proActiveThanks =>
      'Vos avantages Pro sont actifs. Merci de soutenir l\'app.';

  @override
  String get proActivePending =>
      'Votre achat a bien été effectué. L\'activation de vos avantages Pro sur votre compte peut prendre une minute.';

  @override
  String get proSupport => 'Soutenir l\'app';

  @override
  String get proSupportSubtitle => 'Don ponctuel dans votre navigateur';

  @override
  String get proBenefitsTitle => 'Ce que vous obtenez avec Pro';

  @override
  String get proBenefitRacePlan =>
      'Quand vous ouvrez le plan pour votre épreuve après avoir manqué une séance clé, une sortie longue ou plusieurs jours de suite, il s\'ajuste tout seul.';

  @override
  String get proBenefitCoach =>
      '10 messages au coach IA par jour au lieu de 2, avec des réponses plus longues.';

  @override
  String get proBenefitPlatePhoto =>
      'Enregistrez un repas en le prenant en photo.';

  @override
  String get proBenefitRouteGen =>
      'De meilleures boucles, plus proches de la distance demandée.';

  @override
  String get proBenefitMapMatch =>
      'Vos courses sont calées sur les routes plus vite.';

  @override
  String get proPurchasePending =>
      'Votre paiement est encore en cours. Pro s\'active dès qu\'il est terminé.';

  @override
  String get proPurchaseUnavailable =>
      'Vous ne pouvez pas acheter Pro sur ce téléphone pour le moment. Vérifiez que vous êtes connecté à la boutique d\'applications.';

  @override
  String get aboutTitle => 'À propos et mises à jour';

  @override
  String get aboutVersion => 'Version';

  @override
  String get licensesOpenSource => 'Licences open source';

  @override
  String get licensesOpenSourceSubtitle => 'Paquets tiers intégrés à cette app';

  @override
  String get aboutCheckForUpdates => 'Rechercher des mises à jour';

  @override
  String get aboutCheckingUpdate => 'Recherche de mises à jour…';

  @override
  String get aboutUpdateAvailable => 'Mise à jour disponible';

  @override
  String get aboutUpdateAvailableSubtitle =>
      'Une version plus récente est prête à être installée.';

  @override
  String get aboutUpdate => 'Mettre à jour';

  @override
  String get aboutUpToDate => 'Vous avez la dernière version';

  @override
  String get aboutUpdateUnavailable =>
      'Cette version se met à jour via la boutique depuis laquelle vous l\'avez installée.';

  @override
  String get aboutUpdateFailed =>
      'Impossible de lancer la mise à jour. Réessayez depuis le Play Store.';

  @override
  String get aboutRateApp => 'Noter Threkir';

  @override
  String get aboutRateAppSubtitle =>
      'Laissez une note ou un avis sur la boutique';

  @override
  String get aboutRateFailed =>
      'Impossible d\'ouvrir la page de la boutique. Réessayez plus tard.';

  @override
  String get legalPrivacy => 'Politique de confidentialité';

  @override
  String get legalTerms => 'Conditions d\'utilisation';

  @override
  String get legalCookieNotice => 'Avis relatif aux cookies';

  @override
  String get legalHealthDataNotice => 'Confidentialité des données de santé';

  @override
  String get mapAttributionSemantics =>
      'Attribution des données cartographiques';

  @override
  String mapAttributionProvider(String name) {
    return '© $name';
  }

  @override
  String mapAttributionOsmContributors(String name) {
    return '© les contributeurs $name';
  }

  @override
  String legalCouldNotOpen(String url) {
    return 'Impossible d\'ouvrir $url';
  }

  @override
  String get aboutLegalSection => 'Mentions légales';

  @override
  String get devicesTitle => 'Appareils connectés';

  @override
  String get devicesRenameTitle => 'Renommer l\'appareil';

  @override
  String get devicesCancel => 'Annuler';

  @override
  String get devicesSave => 'Enregistrer';

  @override
  String devicesRenameFailed(Object error) {
    return 'Échec du renommage : $error';
  }

  @override
  String get devicesRemoveTitle => 'Supprimer l\'appareil ?';

  @override
  String get devicesRemoveBodyCurrent =>
      'C\'est l\'appareil que vous utilisez. Le supprimer efface les surcharges de préférences propres à l\'appareil ; l\'appareil reste connecté.';

  @override
  String get devicesRemoveBodyOther =>
      'Supprime l\'entrée de l\'appareil et toutes les surcharges de préférences propres à l\'appareil. L\'appareil reste connecté jusqu\'à la prochaine ouverture de l\'app.';

  @override
  String get devicesRemove => 'Supprimer';

  @override
  String devicesRemoveFailed(Object error) {
    return 'Échec de la suppression : $error';
  }

  @override
  String devicesSaveFailed(Object error) {
    return 'Échec de l\'enregistrement : $error';
  }

  @override
  String get devicesLoadError => 'Impossible de charger les appareils.';

  @override
  String get devicesEmpty =>
      'Aucun appareil pour l\'instant — ils sont enregistrés la première fois qu\'un appareil ouvre l\'app en étant connecté.';

  @override
  String get devicesThisDevice => 'Cet appareil';

  @override
  String devicesLastSeen(String time) {
    return 'Vu pour la dernière fois $time';
  }

  @override
  String devicesOverrideCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count surcharges',
      one: '$count surcharge',
    );
    return '$_temp0';
  }

  @override
  String get devicesJustNow => 'à l\'instant';

  @override
  String devicesMinutesAgo(int minutes) {
    return 'il y a $minutes min';
  }

  @override
  String devicesHoursAgo(int hours) {
    return 'il y a $hours h';
  }

  @override
  String devicesDaysAgo(int days) {
    return 'il y a $days j';
  }

  @override
  String get devicesRename => 'Renommer';

  @override
  String get devicesEditOverrides => 'Modifier les surcharges…';

  @override
  String get devicesEveryKeySet =>
      'Tous les réglages sont déjà dans la liste. Supprimez-en un avant d\'en ajouter un autre.';

  @override
  String get devicesOverridesSheetTitle => 'Surcharges par appareil';

  @override
  String get devicesOverridesSheetDesc =>
      'Ces réglages s\'appliquent uniquement à l\'appareil choisi.';

  @override
  String get devicesNoOverrides => 'Aucune surcharge sur cet appareil.';

  @override
  String get devicesAddOverride => 'Ajouter une surcharge';

  @override
  String get devicesPickKey => 'Choisir un réglage';

  @override
  String get devicesEnterWholeNumber => 'Saisissez un nombre entier.';

  @override
  String get devicesEnterNumber => 'Saisissez un nombre (p. ex. 0,8).';

  @override
  String get devicesValue => 'Valeur';

  @override
  String get devicesBack => 'Retour';

  @override
  String get devicesAdd => 'Ajouter';

  @override
  String devicesCuesOff(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count désactivées',
      one: '$count désactivée',
    );
    return '$_temp0';
  }

  @override
  String get devicesKeyPreferredUnitLabel => 'Unité préférée';

  @override
  String get devicesKeyPreferredUnitHint =>
      'Unité de distance pour tous les affichages.';

  @override
  String get devicesKeyDefaultActivityLabel => 'Activité par défaut';

  @override
  String get devicesKeyDefaultActivityHint =>
      'Activité présélectionnée sur l\'écran de démarrage.';

  @override
  String get devicesKeyMapStyleLabel => 'Style de carte';

  @override
  String get devicesKeyMapStyleHint =>
      'La carte affichée derrière les itinéraires et les courses.';

  @override
  String get devicesKeyPaceFormatLabel => 'Format d\'allure';

  @override
  String get devicesKeyPaceFormatHint => 'Format d\'affichage de l\'allure.';

  @override
  String get devicesKeyVoiceFeedbackLabel => 'Retour vocal';

  @override
  String get devicesKeyVoiceFeedbackHint =>
      'Énonce les annonces d\'allure / distance pendant une course.';

  @override
  String get devicesKeyVoiceIntervalLabel => 'Intervalle de retour vocal';

  @override
  String get devicesKeyVoiceIntervalHint =>
      'Distance entre les annonces vocales.';

  @override
  String get devicesKeyHapticLabel => 'Retour haptique';

  @override
  String get devicesKeyHapticHint =>
      'Vibration aux changements de tour et de zone d\'allure.';

  @override
  String get devicesKeyKeepScreenOnLabel => 'Garder l\'écran allumé';

  @override
  String get devicesKeyKeepScreenOnHint =>
      'Désactiver l\'atténuation auto de l\'OS pendant l\'enregistrement.';

  @override
  String get gearTitle => 'Équipement';

  @override
  String get gearAddGear => 'Ajouter un équipement';

  @override
  String get gearDeleteTitle => 'Supprimer l\'équipement ?';

  @override
  String gearDeleteBody(String name) {
    return 'Supprimer « $name » ? L\'historique de kilométrage des courses passées sera perdu. Retirez-le plutôt pour conserver les enregistrements.';
  }

  @override
  String get gearCancel => 'Annuler';

  @override
  String get gearDelete => 'Supprimer';

  @override
  String get gearDeletedOffline =>
      'Supprimé localement — sera synchronisé à la reconnexion.';

  @override
  String gearAttached(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$name associé à $count courses.',
      one: '$name associé à $count course.',
    );
    return '$_temp0';
  }

  @override
  String get gearOfflineCached =>
      'Hors ligne — affichage de l\'équipement en cache.';

  @override
  String get gearShoes => 'Chaussures';

  @override
  String get gearBikes => 'Vélos';

  @override
  String get gearRetired => 'RETIRÉ';

  @override
  String get gearEmptyShoes => 'Aucune chaussure pour l\'instant';

  @override
  String get gearEmptyBikes => 'Aucun vélo pour l\'instant';

  @override
  String get gearEmptySubtitle =>
      'Ajoutez une paire pour suivre le kilométrage et recevoir des rappels de remplacement.';

  @override
  String gearRunCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return '$_temp0';
  }

  @override
  String get gearWearDue => 'À remplacer bientôt';

  @override
  String get gearWearWorn => 'Distance de remplacement dépassée';

  @override
  String get gearRetire => 'Retirer';

  @override
  String get gearRestore => 'Réactiver';

  @override
  String get gearRotationsTitle => 'Rotations';

  @override
  String get gearRotationsHint =>
      'Regroupez l\'équipement que vous alternez — un ensemble « Entraînement quotidien », un ensemble « Jour J ». Une rotation n\'est qu\'un regroupement nommé ; elle ne change pas la paire qui marque automatiquement les nouvelles courses.';

  @override
  String get gearRotationsEmpty =>
      'Aucune rotation pour l\'instant. Créez-en une pour regrouper un ensemble de chaussures ou de vélos.';

  @override
  String get gearRotationsLoadFailed =>
      'Impossible de charger vos rotations. Rien n\'a été supprimé. Vérifiez votre connexion et réessayez.';

  @override
  String get gearRotationName => 'Nom de la rotation';

  @override
  String get gearRotationNew => 'Nouvelle rotation';

  @override
  String get gearRotationCreate => 'Créer';

  @override
  String get gearRotationRename => 'Renommer';

  @override
  String get gearRotationManage => 'Modifier l\'équipement';

  @override
  String gearRotationManageTitle(String name) {
    return 'Équipement dans « $name »';
  }

  @override
  String get gearRotationDeleteTitle => 'Supprimer la rotation ?';

  @override
  String gearRotationDeleteBody(String name) {
    return 'Supprimer la rotation « $name » ? Votre équipement n\'est pas affecté — seul le regroupement est supprimé.';
  }

  @override
  String gearRotationMemberCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count éléments',
      one: '$count élément',
    );
    return '$_temp0';
  }

  @override
  String get gearRotationNoGear =>
      'Ajoutez d\'abord de l\'équipement, puis vous pourrez le regrouper en rotation.';

  @override
  String gearRotationSaveFailed(Object error) {
    return 'Impossible d\'enregistrer la rotation : $error';
  }

  @override
  String gearRotationDeleteFailed(String error) {
    return 'Impossible de supprimer la rotation : $error';
  }

  @override
  String get gearRotationDone => 'Terminé';

  @override
  String gearRotationNextUp(String name) {
    return 'Prochaine paire : $name';
  }

  @override
  String get gearRotationNextUpWhy => 'La moins usée de cette rotation.';

  @override
  String get gearRotationMakeCurrent => 'Définir comme paire actuelle';

  @override
  String gearRotationMakeCurrentLabel(String name) {
    return 'Définir $name comme paire actuelle — les nouvelles courses seront automatiquement associées à cette paire';
  }

  @override
  String get gearRotationNextUpIsCurrent => 'Déjà la paire actuelle.';

  @override
  String get gearRotationAllWorn =>
      'Toutes les paires ici ont atteint ou dépassé leur objectif de remplacement.';

  @override
  String gearRotationMakeCurrentFailed(Object error) {
    return 'Impossible de changer la paire actuelle : $error';
  }

  @override
  String get privacyZonesSaved => 'Zones de confidentialité enregistrées.';

  @override
  String privacyZonesSaveFailed(Object error) {
    return 'Échec de l\'enregistrement : $error';
  }

  @override
  String privacyZonesLatestChangeNotSaved(Object error) {
    return 'Votre dernière modification n\'a pas été enregistrée : $error';
  }

  @override
  String get settingsWaitingNotKept =>
      'Certaines modifications de vos réglages n\'ont pas été appliquées. Vérifiez que vos réglages sont corrects.';

  @override
  String get privacyZonesSavedOnPhone =>
      'Enregistré sur ce téléphone uniquement. La synchronisation se fera dès que vous serez de nouveau en ligne ; d\'ici là, vos zones précédentes restent appliquées.';

  @override
  String get privacyZonesUnsaved =>
      'Vous avez des modifications non enregistrées.';

  @override
  String get privacyZonesSaving =>
      'Enregistrement des zones de confidentialité…';

  @override
  String get privacyZonesSave => 'Enregistrer';

  @override
  String get privacyZonesHint =>
      'Touchez la carte pour ajouter une zone. Les traces sur les surfaces publiques voient leur début et leur fin masqués au-delà du rayon de la zone.';

  @override
  String get privacyZonesSearchHint => 'Rechercher des lieux…';

  @override
  String get privacyZonesRadius => 'Rayon';

  @override
  String privacyZonesRadiusMeters(int meters) {
    return '$meters m';
  }

  @override
  String privacyZonesRaisedToFloor(int count, int meters) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count zones faisaient moins de $meters m et couvrent désormais $meters m, la taille minimale d\'une zone.',
      one:
          '$count zone faisait moins de $meters m et couvre désormais $meters m, la taille minimale d\'une zone.',
    );
    return '$_temp0';
  }

  @override
  String privacyZonesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count zones — touchez un repère pour le supprimer.',
      one: '$count zone — touchez un repère pour la supprimer.',
    );
    return '$_temp0';
  }

  @override
  String get privacyZonesClearAll => 'Tout effacer';

  @override
  String get privacyZonesRemoveTitle =>
      'Supprimer la zone de confidentialité ?';

  @override
  String get privacyZonesRemoveBody =>
      'Cette zone masque vos traces à proximité dans les partages publics. La supprimer réexpose cette zone.';

  @override
  String get privacyZonesRemoveSemantics =>
      'Supprimer la zone de confidentialité';

  @override
  String get privacyZonesClearAllTitle =>
      'Effacer toutes les zones de confidentialité ?';

  @override
  String get privacyZonesClearAllBody =>
      'Cela supprime toutes les zones et réexpose toutes ces zones dans les partages publics.';

  @override
  String get privacyZonesDiscardBody =>
      'Vous avez des zones de confidentialité non enregistrées. Quitter sans enregistrer ?';

  @override
  String get discardChangesTitle => 'Ignorer les modifications ?';

  @override
  String get discardChangesBody =>
      'Vous avez des modifications non enregistrées. Quitter sans enregistrer ?';

  @override
  String get discardChangesCancel => 'Annuler';

  @override
  String get discardChangesDiscard => 'Ignorer';

  @override
  String get discardChangesBusy =>
      'Enregistrement en cours. Vous pourrez quitter une fois terminé.';

  @override
  String get prefsTitle => 'Préférences';

  @override
  String get prefsPageDisplay => 'Unités et affichage';

  @override
  String get prefsPageDisplaySummary =>
      'Langue, thème, unités de distance et de poids, cartes et délai d\'annulation.';

  @override
  String get prefsPageRecording => 'Enregistrement et voix';

  @override
  String get prefsPageRecordingSummary =>
      'L\'activité par défaut d\'un nouvel enregistrement et ce que votre téléphone ou votre montre annonce pendant la course.';

  @override
  String get prefsPageTraining => 'Entraînement';

  @override
  String get prefsPageTrainingSummary =>
      'Votre objectif de distance hebdomadaire, votre fréquence cardiaque et vos zones, votre ravitaillement en compétition et le ton du coach.';

  @override
  String get prefsPagePrivacy => 'Confidentialité et partage';

  @override
  String get prefsPagePrivacySummary =>
      'Qui voit vos courses, si d\'autres coureurs peuvent vous trouver, les zones de confidentialité et les rapports d\'erreur.';

  @override
  String get prefsPageNotifications => 'Notifications';

  @override
  String get prefsPageNotificationsSummary =>
      'Les e-mails et alertes push que vous recevez, et les e-mails facultatifs auxquels vous pouvez vous inscrire.';

  @override
  String get prefsOfflineNotice =>
      'Hors ligne — vos modifications restent sur cet appareil et seront synchronisées à la reconnexion.';

  @override
  String get prefsUnitMetric => 'km, m';

  @override
  String get prefsUnitImperial => 'mi, ft';

  @override
  String prefsSyncedSuffix(String base) {
    return '$base · synchronisé avec vos autres appareils';
  }

  @override
  String get prefsClear => 'Effacer';

  @override
  String get prefsCancel => 'Annuler';

  @override
  String prefsValueOutOfRange(String min, String max) {
    return 'Saisissez une valeur entre $min et $max.';
  }

  @override
  String get prefsSave => 'Enregistrer';

  @override
  String get prefsSplitInterval => 'Intervalle de split';

  @override
  String get prefsSplitIntervalDefault => 'Par défaut';

  @override
  String prefsSplitIntervalDefaultSubtitle(String run, String cycle) {
    return 'Par défaut ($run en course, $cycle à vélo)';
  }

  @override
  String get prefsSplitPaceMode => 'Annonce des splits';

  @override
  String get prefsSplitPaceModeSubtitle => 'Quelle allure chaque split annonce';

  @override
  String get prefsSplitPaceModeSplit => 'Allure du split';

  @override
  String get prefsSplitPaceModeAverage => 'Allure moyenne';

  @override
  String get prefsSplitPaceModeBoth => 'Les deux';

  @override
  String get prefsSplitPaceModeInfo =>
      'À chaque split, choisissez l\'allure que vous entendez : celle de ce seul split, votre allure moyenne depuis le début de la course, ou les deux. Pratique pour tenir un effort régulier. Exemple : « 1 kilomètre. Allure moyenne, 5 minutes 45 secondes au kilomètre. »';

  @override
  String get prefsTargetPace => 'Allure cible';

  @override
  String get prefsTargetPaceInfo =>
      'L\'allure que vous voulez tenir. Seule, elle reste silencieuse — activez le repère vocal « Alertes d\'écart d\'allure » pour entendre « accélérez » ou « ralentissez » quand vous vous en écartez de plus de 30 secondes. Exemple : « Accélérez de 8 secondes. »';

  @override
  String get prefsCueInfoTooltip => 'Qu\'est-ce que c\'est ?';

  @override
  String get prefsLivePaceAlert => 'Allure cible';

  @override
  String get prefsLivePaceAlertMin => 'min';

  @override
  String get prefsLivePaceAlertSec => 's';

  @override
  String get prefsLivePaceAlertOff =>
      'Non définie — définissez une cible, puis activez les alertes d\'écart d\'allure';

  @override
  String prefsLivePaceAlertOn(String pace, String paceLabel) {
    return '$pace $paceLabel — les alertes d\'écart d\'allure parlent dès 30 s d\'écart';
  }

  @override
  String get prefsPaceFormatMinPerKm => 'Minutes par km';

  @override
  String get prefsPaceFormatMinPerMi => 'Minutes par mile';

  @override
  String get prefsPaceFormatKph => 'km/h';

  @override
  String get prefsPaceFormatMph => 'mph';

  @override
  String get prefsWeightUnit => 'Unité de poids';

  @override
  String get prefsWeightUnitKg => 'Kilogrammes (kg)';

  @override
  String get prefsWeightUnitLbs => 'Livres (lbs)';

  @override
  String get prefsNotSet => 'Non défini';

  @override
  String prefsHrZonesSummary(String zones) {
    return '$zones bpm';
  }

  @override
  String prefsWeeklyGoalSummary(String distance, String unit) {
    return '$distance $unit / semaine';
  }

  @override
  String get prefsMapStyle => 'Style de carte';

  @override
  String get prefsMapStyleStreets => 'Rues';

  @override
  String get prefsMapStyleSatellite => 'Satellite';

  @override
  String get prefsMapStyleOutdoors => 'Plein air';

  @override
  String get prefsMapStyleDark => 'Sombre';

  @override
  String get prefsDefaultRunVisibility => 'Visibilité par défaut des courses';

  @override
  String get prefsCoachPersonality => 'Personnalité du coach';

  @override
  String get prefsCoachSupportive => 'Encourageant';

  @override
  String get prefsCoachDrillSergeant => 'Sergent instructeur';

  @override
  String get prefsCoachAnalytical => 'Analytique';

  @override
  String get prefsEmailNotifications => 'Notifications par e-mail';

  @override
  String get prefsEmailNotifAll => 'Toutes';

  @override
  String get prefsEmailNotifImportant => 'Importantes uniquement';

  @override
  String get prefsEmailNotifOff => 'Désactivées';

  @override
  String get prefsPushNotifications => 'Notifications push';

  @override
  String get prefsPushNotifAll => 'Toutes';

  @override
  String get prefsPushNotifImportant => 'Importantes uniquement';

  @override
  String get prefsPushNotifOff => 'Désactivées';

  @override
  String get prefsEmailWeeklyDigest => 'E-mail récapitulatif hebdomadaire';

  @override
  String get prefsEmailWeeklyDigestHint =>
      'Inscrivez-vous à un récapitulatif hebdomadaire de votre entraînement et des temps forts de la communauté. Désactivé par défaut ; distinct de vos e-mails de notification.';

  @override
  String get prefsEmailLifecycleDrip => 'E-mail de conseils et encouragements';

  @override
  String get prefsEmailLifecycleDripHint =>
      'Inscrivez-vous pour recevoir occasionnellement des rappels de prise en main, de réengagement et de série. Désactivé par défaut ; distinct de votre récapitulatif hebdomadaire et de vos e-mails de notification.';

  @override
  String get prefsEmailNewDeviceAlerts =>
      'Alertes de connexion depuis un nouvel appareil';

  @override
  String get prefsEmailNewDeviceAlertsHint =>
      'Me prévenir par e-mail la première fois que mon compte se connecte depuis un navigateur ou un appareil qu\'il n\'a jamais utilisé. Les avis de changement de mot de passe sont toujours envoyés et ne peuvent pas être désactivés.';

  @override
  String get prefsNotifyWorkoutReminder => 'Séance du jour';

  @override
  String get prefsNotifyWorkoutReminderHint =>
      'Le matin d\'une séance prévue, me le rappeler dans la boîte de réception, par e-mail et par notification.';

  @override
  String get prefsEmailReOptInFailed =>
      'Impossible d\'annuler votre désabonnement précédent. Les e-mails peuvent rester bloqués ; réessayez.';

  @override
  String get prefsWeekStart => 'La semaine commence le';

  @override
  String get prefsWeekStartMonday => 'Lundi';

  @override
  String get prefsWeekStartSunday => 'Dimanche';

  @override
  String get prefsDefaultActivity => 'Activité par défaut';

  @override
  String get prefsDateOfBirth => 'Date de naissance';

  @override
  String get prefsRestingHr => 'Fréquence cardiaque au repos';

  @override
  String get prefsMaxHr => 'Fréquence cardiaque maximale';

  @override
  String get prefsMaxHrNotSet => 'Non défini — repli sur 208 − 0,7 × âge';

  @override
  String prefsHrBpm(int bpm) {
    return '$bpm bpm';
  }

  @override
  String get prefsSectionFueling => 'Ravitaillement en compétition';

  @override
  String get prefsCarbsPerHour => 'Glucides par heure';

  @override
  String prefsCarbsPerHourValue(int grams) {
    return '$grams g/h';
  }

  @override
  String get prefsFluidPerHour => 'Liquide par heure';

  @override
  String prefsFluidPerHourValue(int ml) {
    return '$ml ml/h';
  }

  @override
  String get prefsHrZones => 'Zones de fréquence cardiaque';

  @override
  String get prefsHrZonesDialogTitle =>
      'Zones de fréquence cardiaque (limites supérieures, bpm)';

  @override
  String get prefsWeeklyGoal => 'Objectif de distance hebdomadaire';

  @override
  String get prefsSectionActivityRecording => 'Activité et enregistrement';

  @override
  String get prefsSectionAiCoach => 'Coach IA';

  @override
  String get prefsGroupLanguageTheme => 'Langue et thème';

  @override
  String get prefsGroupUnits => 'Unités';

  @override
  String get prefsGroupMapsPages => 'Cartes et pages';

  @override
  String get prefsGroupVoiceFeedback => 'Retour vocal';

  @override
  String get prefsGroupWeeklyGoal => 'Objectif hebdomadaire';

  @override
  String get prefsGroupHeartRate => 'Zones de fréquence cardiaque';

  @override
  String get prefsGroupPlans => 'Plans d\'entraînement';

  @override
  String get prefsGroupYourRuns => 'Vos courses';

  @override
  String get prefsGroupBeingFound => 'Être trouvé';

  @override
  String get prefsGroupTelemetry => 'Confidentialité et télémétrie';

  @override
  String get prefsGroupEmailPush => 'E-mail et notifications push';

  @override
  String get prefsGroupOptionalEmails => 'E-mails facultatifs';

  @override
  String get prefsSignInToEdit =>
      'Connectez-vous pour modifier les réglages de profil qui se synchronisent sur tous vos appareils.';

  @override
  String get prefsSyncNotReady =>
      'Chargement de vos réglages synchronisés. S\'ils restent grisés, vérifiez votre connexion.';

  @override
  String get prefsUseMiles => 'Utiliser les miles';

  @override
  String get prefsDarkMode => 'Mode sombre';

  @override
  String get prefsAudioCues => 'Repères audio';

  @override
  String get prefsAudioCuesSubtitle =>
      'Annonce les splits, l\'allure et d\'autres repères pendant la course, ainsi que chaque étape d\'un plan de séance';

  @override
  String get prefsSessionHalfwayCall => 'Annonce de mi-parcours en séance';

  @override
  String get prefsSessionHalfwayCallSubtitle =>
      'Dire « Moitié » une fois pendant un maintien de 30 secondes ou plus dans un plan de séance';

  @override
  String get prefsMinimalVoiceCues => 'Repères vocaux minimaux';

  @override
  String get prefsMinimalVoiceCuesSubtitle =>
      'Ignore les rappels bavards de mi-répétition et de dérive d\'allure';

  @override
  String get prefsKeepScreenOn => 'Garder l\'écran allumé';

  @override
  String get prefsKeepScreenOnSubtitle =>
      'Garde l\'écran allumé pendant toute la course. Consomme nettement plus de batterie sur les longues courses.';

  @override
  String get prefsDimScreenWhileRecording =>
      'Assombrir l\'écran pendant l\'enregistrement';

  @override
  String get prefsDimScreenWhileRecordingSubtitle =>
      'Assombrit la carte pendant une course pour économiser la batterie. Les statistiques restent lisibles.';

  @override
  String get prefsAdvancedGps => 'GPS avancé';

  @override
  String get prefsAdvancedGpsSubtitle =>
      'Enregistre une trace plus détaillée. La distance ne change pas.';

  @override
  String get prefsLongCourseSparseFixes => 'GPS économe sur les longs parcours';

  @override
  String get prefsLongCourseSparseFixesSubtitle =>
      'Expérimental, Android uniquement. Pendant le chronométrage d\'un parcours de parc, une position GPS toutes les 5 s entre les points de contrôle et chaque seconde à proximité. Le gain de batterie n\'a pas encore été mesuré.';

  @override
  String get prefsShowRawTrack => 'Afficher la trace GPS brute';

  @override
  String get prefsShowRawTrackSubtitle =>
      'Affiche la ligne enregistrée non ajustée sur la carte de course, même lorsqu\'une trace corrigée existe';

  @override
  String get prefsShowCalories => 'Afficher les estimations de calories';

  @override
  String get prefsShowCaloriesHint =>
      'Estimées à partir de la distance et du poids corporel (70 kg par défaut si non renseigné). Désactivez pour masquer les calories sur les pages de course.';

  @override
  String get prefsShowMascot => 'Afficher Grisnir';

  @override
  String get prefsShowMascotHint =>
      'Le bouc de Threkir. Il se repose avec vous les jours de repos et se tient dans un coin de vos images partagées.';

  @override
  String get prefsDefaultRunPrivacy => 'Confidentialité par défaut des courses';

  @override
  String get prefsDiscoverable => 'Apparaître dans la recherche par nom';

  @override
  String get prefsDiscoverableSubtitle =>
      'Si désactivé, votre compte n\'apparaît pas lorsque d\'autres coureurs recherchent par nom d\'affichage. Vos courses publiques et votre profil restent accessibles à quiconque possède l\'URL.';

  @override
  String get dashboardCoachTooltip => 'Coach';

  @override
  String get dashboardRecapTooltip => 'Année en course';

  @override
  String get dashboardWelcomeTitle => 'Bienvenue !';

  @override
  String get dashboardWelcomeBody =>
      'Votre tableau de bord se remplit dès que vous enregistrez une activité, définissez un objectif ou importez votre historique.';

  @override
  String get dashboardSetGoal => 'Définir un objectif';

  @override
  String get dashboardImportRuns => 'Importer des courses';

  @override
  String get dashboardFirstRunBodyWithPlan =>
      'Votre plan est prêt ci-dessus. Enregistrez votre première course et cette page se remplit : votre distance, votre allure et votre avancement dans le plan.';

  @override
  String get dashboardFirstRunGymHint => 'Plutôt musculation ?';

  @override
  String get dashboardFirstRunGymAction =>
      'Enregistrer une séance de musculation';

  @override
  String get dashboardPeriodMonth => 'Mois';

  @override
  String get dashboardPeriodAllTime => 'Tout';

  @override
  String get dashboardSectionStreak => 'Série';

  @override
  String get dashboardWeekStripTitle => 'Cette semaine';

  @override
  String dashboardWeekStripCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count activités',
      one: '$count activité',
    );
    return '$_temp0';
  }

  @override
  String dashboardWeekStripDayAria(String dow, String dist) {
    return '$dow : $dist';
  }

  @override
  String dashboardWeekStripDayRestAria(String dow) {
    return '$dow : jour de repos';
  }

  @override
  String get dashboardSectionLast20Weeks => '20 dernières semaines';

  @override
  String get dashboardSectionRecentLifts => 'Séances récentes';

  @override
  String get dashboardViewAllGym => 'Tout voir';

  @override
  String get dashboardSectionPersonalBests => 'Records personnels';

  @override
  String get dashboardLongestRun => 'Course la plus longue';

  @override
  String dashboardFastestDistance(String distance) {
    return 'Plus rapide sur $distance';
  }

  @override
  String dashboardPbAgeGrade(String percent) {
    return '$percent indice d\'âge';
  }

  @override
  String get dashboardAgeGradesLoadFailed =>
      'Impossible de charger vos indices d\'âge.';

  @override
  String get dashboardGoals => 'Objectifs';

  @override
  String get dashboardAdd => 'Ajouter';

  @override
  String get dashboardGoalWeekly => 'HEBDOMADAIRE';

  @override
  String get dashboardGoalMonthly => 'MENSUEL';

  @override
  String dashboardGoalTitleFallback(String period) {
    return 'OBJECTIF $period';
  }

  @override
  String get dashboardSetWeeklyGoalA11y =>
      'Définir un objectif de course hebdomadaire';

  @override
  String get dashboardSetFirstGoal => 'Définissez votre premier objectif';

  @override
  String get dashboardSetFirstGoalBody =>
      'Suivez la distance, le temps, l\'allure ou le nombre de courses par semaine ou par mois.';

  @override
  String get dashboardGoalTapToEdit => 'touchez pour modifier';

  @override
  String get dashboardGoalComplete => 'Terminé.';

  @override
  String get dashboardGoalInProgress => 'En cours.';

  @override
  String dashboardGoalA11y(String period, String title, String status) {
    return 'Objectif $period — $title $status';
  }

  @override
  String dashboardRunCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return '$_temp0';
  }

  @override
  String dashboardVert(String value) {
    return '$value de dénivelé';
  }

  @override
  String dashboardPeriodSummaryA11y(
    String label,
    String distance,
    String runs,
    String elevation,
  ) {
    return 'Résumé $label, $distance sur $runs$elevation';
  }

  @override
  String dashboardElevationGainSuffix(String value) {
    return ', $value de dénivelé positif';
  }

  @override
  String get dashboardStreakCurrent => 'Actuelle';

  @override
  String get dashboardStreakHistory => 'Historique';

  @override
  String dashboardStreakDayUnit(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'jours',
      one: 'jour',
      zero: 'jour',
    );
    return '$_temp0';
  }

  @override
  String dashboardStreakBest(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count jours',
      one: '$count jour',
    );
    return 'record $_temp0';
  }

  @override
  String get dashboardStreakAllTimeBest => 'record absolu';

  @override
  String get dashboardStreakRestart => 'courez aujourd\'hui pour la relancer';

  @override
  String get dashboardStreakStart =>
      'courez aujourd\'hui pour en commencer une';

  @override
  String get dashboardHeatmapTitle => 'Activité';

  @override
  String get dashboardHeatmapLess => 'Moins';

  @override
  String get dashboardHeatmapMore => 'Plus';

  @override
  String get dashboardHeatmapTapHint =>
      'Touchez une semaine pour voir son résumé';

  @override
  String get periodWeeklySummary => 'Résumé hebdomadaire';

  @override
  String get periodMonthlySummary => 'Résumé mensuel';

  @override
  String get periodAllTimeSummary => 'Résumé global';

  @override
  String get periodChipWeek => 'Semaine';

  @override
  String get periodChipMonth => 'Mois';

  @override
  String get periodShareTooltip => 'Partager';

  @override
  String get periodPreviousTooltip => 'Précédent';

  @override
  String get periodNextTooltip => 'Suivant';

  @override
  String get periodStatDistance => 'Distance';

  @override
  String get periodStatRuns => 'Courses';

  @override
  String get periodStatTime => 'Temps';

  @override
  String get periodStatAvgPace => 'Allure moy.';

  @override
  String get periodEmptyWeek => 'Aucune course cette semaine';

  @override
  String get periodEmptyMonth => 'Aucune course ce mois-ci';

  @override
  String get periodShareSummary => 'Partager le résumé';

  @override
  String get periodShareText => 'Texte';

  @override
  String get periodShareImage => 'Image';

  @override
  String get periodShareImageFailed =>
      'Impossible de créer l\'image de partage';

  @override
  String get periodShareCardTagline => 'MEILLEUR COUREUR';

  @override
  String get periodShareStatDistance => 'DISTANCE';

  @override
  String get periodShareStatRuns => 'COURSES';

  @override
  String get periodShareStatTime => 'TEMPS';

  @override
  String get periodShareStatAvgPace => 'ALLURE MOY.';

  @override
  String get trainingLoadTitle => 'Forme, fatigue et fraîcheur';

  @override
  String trainingLoadSubtitleHr(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'les $days derniers jours',
      one: 'le $days dernier jour',
    );
    return 'TRIMP basé sur la fréquence cardiaque sur $_temp0.';
  }

  @override
  String get trainingLoadSubtitleVolume =>
      'Basé sur le volume — définissez votre FC de repos et max et enregistrez avec une ceinture pour passer au TRIMP.';

  @override
  String get trainingLoadSetHeartRate => 'Définir la fréquence cardiaque';

  @override
  String get trainingLoadEmpty =>
      'Enregistrez quelques courses pour voir votre tendance de forme.';

  @override
  String trainingLoadChartSummary(
    String ctlFrom,
    String ctlTo,
    String atlFrom,
    String atlTo,
    String tsbFrom,
    String tsbTo,
    String from,
    String to,
  ) {
    return 'Forme de $ctlFrom à $ctlTo, fatigue de $atlFrom à $atlTo, fraîcheur de $tsbFrom à $tsbTo, du $from au $to';
  }

  @override
  String get trainingLoadLegendFitness => 'Forme';

  @override
  String get trainingLoadLegendFatigue => 'Fatigue';

  @override
  String get trainingLoadLegendForm => 'Fraîcheur';

  @override
  String trainingLoadLegendEntry(String label, int value) {
    return '$label · $value';
  }

  @override
  String get trainingLoadReadingLoaded =>
      'Chargé — persévérez et récupérez quand vous êtes prêt.';

  @override
  String get trainingLoadReadingTapered =>
      'Affûté — une grosse séance ne vous cassera pas.';

  @override
  String get trainingLoadReadingBalanced =>
      'Équilibré — jour facile ou jour dur, à vous de choisir.';

  @override
  String get trainingLoadIncludesLifts =>
      'Séances de musculation incluses — elles ajoutent aussi de la fatigue.';

  @override
  String get trainingLoadLowConfidenceMedication =>
      'Moins fiable : vous avez indiqué qu\'un médicament modifie votre fréquence cardiaque, ce qui sous-estime la charge cardiaque.';

  @override
  String get intensityTitle => 'INTENSITÉ D\'ENTRAÎNEMENT';

  @override
  String intensityWindow(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days derniers jours',
      one: '$days dernier jour',
    );
    return '$_temp0';
  }

  @override
  String intensityBasedOn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses avec FC',
      one: '$count course avec FC',
    );
    return 'D\'après $_temp0';
  }

  @override
  String get mileageTitle => 'Distance';

  @override
  String get mileageWeek => 'Semaine';

  @override
  String get mileageMonth => 'Mois';

  @override
  String get mileageYear => 'Année';

  @override
  String get mileageThisWeek => 'cette semaine';

  @override
  String get mileageThisMonth => 'ce mois-ci';

  @override
  String get mileageThisYear => 'cette année';

  @override
  String get fitnessTitle => 'Forme';

  @override
  String get fitnessRecoveryAdviceNoData =>
      'Pas encore assez de données — enregistrez quelques courses avec la fréquence cardiaque, puis réessayez.';

  @override
  String get fitnessRecoveryAdviceWelcomeBack =>
      'Bon retour. Vos chiffres de fraîcheur sont repartis de zéro après la pause — reprenez progressivement avec des courses faciles et régulières avant toute séance difficile.';

  @override
  String get fitnessRecoveryAdviceHeavyLoad =>
      'Vous êtes très chargé — course facile ou jour de repos aujourd\'hui.';

  @override
  String get fitnessRecoveryAdviceBuilding =>
      'Votre forme est encore en construction. Misez sur la régularité ; une séance de qualité par semaine suffit pour l\'instant.';

  @override
  String get fitnessRecoveryAdviceLoaded =>
      'Chargé, mais dans une zone de développement. Facile ou régulier, c\'est ce qu\'il faut aujourd\'hui.';

  @override
  String get fitnessRecoveryAdviceSweetSpot =>
      'Zone idéale — une course régulière ou une séance de tempo convient.';

  @override
  String get fitnessRecoveryAdviceTapering =>
      'Affûtage / regain de fraîcheur — une épreuve ou une séance dure passera bien dans les prochains jours.';

  @override
  String get fitnessRecoveryAdviceVeryFresh =>
      'Très frais — si vous vous affûtez exprès, courez bientôt votre épreuve. Sinon, il est temps de reprendre le développement.';

  @override
  String get fitnessStatVo2Max => 'VO₂ max';

  @override
  String get fitnessStatVo2MaxTooltip =>
      'Votre moteur aérobie : la quantité d\'oxygène que votre corps peut utiliser par minute. Plus c\'est élevé, plus vous êtes en forme.';

  @override
  String get fitnessStatVdot => 'VDOT';

  @override
  String get fitnessStatVdotTooltip =>
      'Le score de forme de course de Daniels d\'après votre meilleur effort récent en compétition. Détermine vos allures d\'entraînement.';

  @override
  String get fitnessStatRuns => 'Courses';

  @override
  String get fitnessStatRunsTooltip =>
      'Courses récentes assez longues pour compter dans votre estimation de forme.';

  @override
  String fitnessNextHardSession(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Prochaine séance difficile dans ~$days jours de course facile.',
      one: 'Prochaine séance difficile dans ~$days jour de course facile.',
    );
    return '$_temp0';
  }

  @override
  String get fitnessStatCtl => 'Forme (CTL)';

  @override
  String get fitnessStatCtlTooltip =>
      'Votre charge d\'entraînement glissante sur 42 jours. Se construit lentement ; c\'est votre base d\'endurance.';

  @override
  String get fitnessStatAtl => 'Fatigue (ATL)';

  @override
  String get fitnessStatAtlTooltip =>
      'Votre charge des 7 derniers jours. Monte vite après les grosses séances et baisse avec le repos.';

  @override
  String get fitnessStatTsb => 'Fraîcheur (TSB)';

  @override
  String get fitnessStatTsbTooltip =>
      'Forme moins fatigue. Positif = frais et prêt à courir ; négatif = encore fatigué.';

  @override
  String get runSocialActivity => 'Activité';

  @override
  String get runSocialNoComments => 'Pas encore de commentaires.';

  @override
  String get runSocialReplyHint => 'Écrivez une réponse…';

  @override
  String get runSocialCommentHint => 'Ajoutez un commentaire…';

  @override
  String get runSocialRunnerFallback => 'Coureur';

  @override
  String get runSocialReply => 'Répondre';

  @override
  String get runSocialDelete => 'Supprimer';

  @override
  String get runSocialReportComment => 'Signaler le commentaire';

  @override
  String get runSocialReportReply => 'Signaler la réponse';

  @override
  String get runSocialPost => 'Publier';

  @override
  String get runSocialCancel => 'Annuler';

  @override
  String get kudosGiveLabel => 'Donner des kudos';

  @override
  String get kudosRemoveLabel => 'Retirer les kudos';

  @override
  String get kudosViewCommentsLabel => 'Voir les commentaires';

  @override
  String runSocialKudosError(String error) {
    return 'Impossible de mettre à jour les kudos : $error';
  }

  @override
  String runSocialPostError(String error) {
    return 'Échec de la publication : $error';
  }

  @override
  String runSocialDeleteError(String error) {
    return 'Échec de la suppression : $error';
  }

  @override
  String get runSocialReactionsLabel => 'Réactions';

  @override
  String get runSocialReactionFire => 'En feu';

  @override
  String get runSocialReactionStrong => 'Solide';

  @override
  String get runSocialReactionTrophy => 'Champion';

  @override
  String get runSocialReactionThumbsUp => 'Bien joué';

  @override
  String get runSocialReactionWave => 'Coucou';

  @override
  String runSocialReactWith(String label) {
    return 'Réagir avec « $label »';
  }

  @override
  String runSocialRemoveReaction(String label) {
    return 'Retirer votre réaction « $label »';
  }

  @override
  String runSocialReactionError(String error) {
    return 'Impossible de mettre à jour votre réaction : $error';
  }

  @override
  String get runSocialLikeComment => 'J\'aime ce commentaire';

  @override
  String get runSocialUnlikeComment => 'Je n\'aime plus ce commentaire';

  @override
  String runSocialLikeError(String error) {
    return 'Impossible de mettre à jour votre j\'aime : $error';
  }

  @override
  String get runSocialMentionSuggestions => 'Personnes à mentionner';

  @override
  String get runSocialMentionSearchFailed =>
      'Impossible de rechercher des personnes.';

  @override
  String get runPhotosLoading => 'Chargement des photos…';

  @override
  String get runPhotosTitle => 'Photos';

  @override
  String get runPhotosAdd => 'Ajouter une photo';

  @override
  String get photoCaptionLabel => 'Légende (facultatif)';

  @override
  String get runPhotosCancel => 'Annuler';

  @override
  String get runPhotosSave => 'Enregistrer';

  @override
  String get runPhotosUpload => 'Téléverser';

  @override
  String get runPhotosUploading => 'Téléversement…';

  @override
  String get runPhotosEditCaption => 'Modifier la légende';

  @override
  String get runPhotosDeleteTooltip => 'Supprimer la photo';

  @override
  String get runPhotosDeleteTitle => 'Supprimer la photo ?';

  @override
  String get runPhotosDeleteBody =>
      'La photo sera définitivement retirée de la course.';

  @override
  String get runPhotosDeleteConfirm => 'Supprimer';

  @override
  String get runPhotosPermissionDenied =>
      'L\'accès aux photos est nécessaire pour ajouter une photo. Vous pouvez l\'autoriser dans les Réglages.';

  @override
  String get runPhotosOpenSettings => 'Ouvrir les réglages';

  @override
  String get runPhotosPickerFailed =>
      'Impossible d\'ouvrir le sélecteur de photos. Veuillez réessayer.';

  @override
  String runPhotosUploadError(String error) {
    return 'Échec du téléversement : $error';
  }

  @override
  String runPhotosDeleteError(String error) {
    return 'Échec de la suppression : $error';
  }

  @override
  String runPhotosCaptionError(String error) {
    return 'Impossible de mettre à jour la légende : $error';
  }

  @override
  String get routePhotosLoading => 'Chargement des photos…';

  @override
  String get routePhotosTitle => 'Photos';

  @override
  String get routePhotosAdd => 'Ajouter une photo';

  @override
  String get routePhotosCancel => 'Annuler';

  @override
  String get routePhotosSave => 'Enregistrer';

  @override
  String get routePhotosUpload => 'Téléverser';

  @override
  String get routePhotosUploading => 'Téléversement…';

  @override
  String get routePhotosEditCaption => 'Modifier la légende';

  @override
  String get routePhotosDeleteTooltip => 'Supprimer la photo';

  @override
  String get routePhotosDeleteTitle => 'Supprimer la photo ?';

  @override
  String get routePhotosDeleteBody =>
      'La photo sera définitivement retirée de l\'itinéraire.';

  @override
  String get routePhotosDeleteConfirm => 'Supprimer';

  @override
  String routePhotosPickerError(String error) {
    return 'Impossible d\'ouvrir le sélecteur : $error';
  }

  @override
  String routePhotosUploadError(String error) {
    return 'Échec du téléversement : $error';
  }

  @override
  String routePhotosDeleteError(String error) {
    return 'Échec de la suppression : $error';
  }

  @override
  String routePhotosCaptionError(String error) {
    return 'Impossible de mettre à jour la légende : $error';
  }

  @override
  String get clubPhotosLoading => 'Chargement des photos…';

  @override
  String get clubPhotosTitle => 'Photos';

  @override
  String get clubPhotosAdd => 'Ajouter une photo';

  @override
  String get clubPhotosEmpty => 'Aucune photo dans ce club pour l\'instant.';

  @override
  String get clubPhotosCancel => 'Annuler';

  @override
  String get clubPhotosSave => 'Enregistrer';

  @override
  String get clubPhotosUpload => 'Téléverser';

  @override
  String get clubPhotosUploading => 'Téléversement…';

  @override
  String get clubPhotosEditCaption => 'Modifier la légende';

  @override
  String get clubPhotosDeleteTooltip => 'Supprimer la photo';

  @override
  String get clubPhotosDeleteTitle => 'Supprimer la photo ?';

  @override
  String get clubPhotosDeleteBody =>
      'La photo sera définitivement retirée du club.';

  @override
  String get clubPhotosDeleteConfirm => 'Supprimer';

  @override
  String clubPhotosPickerError(String error) {
    return 'Impossible d\'ouvrir le sélecteur : $error';
  }

  @override
  String clubPhotosUploadError(String error) {
    return 'Échec du téléversement : $error';
  }

  @override
  String clubPhotosDeleteError(String error) {
    return 'Échec de la suppression : $error';
  }

  @override
  String clubPhotosCaptionError(String error) {
    return 'Impossible de mettre à jour la légende : $error';
  }

  @override
  String get runSegEffortsRankUnknown => 'Classement indisponible';

  @override
  String get runSegEffortsStateExcluded => 'Exclu';

  @override
  String get runSegEffortsStateUnderReview => 'En cours d\'examen';

  @override
  String get runSegEffortsChecking => 'Vérification des segments…';

  @override
  String get runSegEffortsCheckSlow =>
      'Cela prend du temps. Rouvrez cette course plus tard pour voir ses temps de segment.';

  @override
  String get runSegEffortsNoRoute =>
      'Les segments sont associés par itinéraire — liez cette course à un itinéraire enregistré pour figurer dans ses classements.';

  @override
  String get runSegEffortsEmpty =>
      'Aucune tentative de segment sur cette course.';

  @override
  String get runSegEffortsUntimed =>
      'Cette course n\'a pas été chronométrée sur les segments de cet itinéraire.';

  @override
  String get workoutReviewTitle => 'Séance';

  @override
  String get workoutReviewColStep => 'Étape';

  @override
  String get workoutReviewColPlan => 'Plan';

  @override
  String get workoutReviewColActual => 'Réel';

  @override
  String get workoutReviewColPace => 'Allure';

  @override
  String get workoutReviewColDelta => 'Δ';

  @override
  String get workoutReviewSkip => 'ignoré';

  @override
  String get workoutReviewLabelWarmup => 'Échauffement';

  @override
  String get workoutReviewLabelCooldown => 'Récupération';

  @override
  String get workoutReviewLabelSteady => 'Constant';

  @override
  String get workoutReviewLabelRep => 'Rép.';

  @override
  String workoutReviewLabelRepN(int index, int total) {
    return 'Rép. $index/$total';
  }

  @override
  String get workoutReviewLabelRecovery => 'Récup.';

  @override
  String workoutReviewLabelRecoveryN(int index, int total) {
    return 'Récup. $index/$total';
  }

  @override
  String get workoutReviewLabelWalk => 'Marche';

  @override
  String workoutReviewLabelWalkN(int index, int total) {
    return 'Marche $index/$total';
  }

  @override
  String get workoutReviewAdherenceCompleted => 'Terminée';

  @override
  String get workoutReviewAdherencePartial => 'Partielle';

  @override
  String get workoutReviewAdherenceAbandoned => 'Abandonnée';

  @override
  String get segmentsPanelTitle => 'Segments';

  @override
  String get segmentsPanelNew => 'Nouveau segment';

  @override
  String get segmentsPanelCancel => 'Annuler';

  @override
  String get segmentsPanelLoading => 'Chargement des segments…';

  @override
  String get segmentsPanelEmpty =>
      'Aucun segment sur cet itinéraire pour le moment.';

  @override
  String get segmentsPanelLoadError => 'Impossible de charger les segments';

  @override
  String get segmentsPanelLeaderboardError =>
      'Impossible de charger le classement';

  @override
  String get segmentsPanelNameLabel => 'Nom';

  @override
  String get segmentsPanelNameHint => 'Montée infernale';

  @override
  String get segmentsPanelStartLabel => 'Début (m)';

  @override
  String get segmentsPanelEndLabel => 'Fin (m)';

  @override
  String segmentsPanelRouteHint(int metres) {
    return 'l\'itinéraire fait $metres m';
  }

  @override
  String get segmentsPanelCreate => 'Créer';

  @override
  String get segmentsPanelDeleteTooltip => 'Supprimer le segment';

  @override
  String get segmentsPanelDeleteTitle => 'Supprimer le segment ?';

  @override
  String segmentsPanelDeleteBody(String name) {
    return '« $name » sera supprimé.';
  }

  @override
  String get segmentsPanelDeleteConfirm => 'Supprimer';

  @override
  String get segmentsPanelErrEndAfterStart =>
      'La fin doit être supérieure au début';

  @override
  String get segmentsPanelErrMinLength =>
      'Le segment doit faire au moins 100 m';

  @override
  String get segmentsPanelErrNameRequired => 'Saisissez un nom de segment';

  @override
  String segmentsPanelCreateError(String error) {
    return 'Impossible de créer le segment : $error';
  }

  @override
  String segmentsPanelDeleteError(String error) {
    return 'Échec de la suppression : $error';
  }

  @override
  String get segmentsPanelAllGenders => 'Tous les genres';

  @override
  String get segmentsPanelGenderMen => 'Hommes';

  @override
  String get segmentsPanelGenderWomen => 'Femmes';

  @override
  String get segmentsPanelAllAges => 'Tous les âges';

  @override
  String get segmentsPanelResetFilters => 'Réinitialiser';

  @override
  String get segmentsPanelLeaderboardLoading => 'Chargement…';

  @override
  String get segmentsPanelLeaderboardEmptyFiltered =>
      'Aucune tentative ne correspond à ce filtre — essayez de l\'élargir.';

  @override
  String get segmentsPanelLeaderboardEmpty =>
      'Aucune tentative pour l\'instant — soyez le premier à courir ce segment.';

  @override
  String get segmentOldMatchNote =>
      'Certaines tentatives plus anciennes ont été mesurées à l\'ancienne, en passant près du départ et de l\'arrivée plutôt qu\'en franchissant les lignes. Chacune est remesurée la prochaine fois que son coureur ouvre la course.';

  @override
  String segmentsPanelCrownBanner(String label) {
    return 'Vous détenez cette couronne — $label.';
  }

  @override
  String get segmentsPanelRunnerFallback => 'Coureur';

  @override
  String get goalEditorTitleNew => 'Nouvel objectif';

  @override
  String get goalEditorTitleEdit => 'Modifier l\'objectif';

  @override
  String get goalEditorNameLabel => 'Nom (facultatif)';

  @override
  String get goalEditorNameHint => 'ex. Kilomètres de base';

  @override
  String get goalEditorPeriod => 'Période';

  @override
  String get goalEditorThisWeek => 'Cette semaine';

  @override
  String get goalEditorThisMonth => 'Ce mois-ci';

  @override
  String get goalEditorTargets => 'Cibles';

  @override
  String get goalEditorTargetsHelp =>
      'Définissez n\'importe quelle combinaison. Les champs vides sont ignorés.';

  @override
  String get goalEditorTargetDistance => 'Distance';

  @override
  String get goalEditorTargetTime => 'Temps';

  @override
  String get goalEditorTargetPace => 'Allure moy.';

  @override
  String get goalEditorTargetRuns => 'Courses';

  @override
  String get goalEditorSuffixMin => 'min';

  @override
  String get goalEditorSuffixRuns => 'courses';

  @override
  String get goalEditorDelete => 'Supprimer';

  @override
  String get goalEditorDeleteTitle => 'Supprimer cet objectif ?';

  @override
  String get goalEditorDeleteMessage =>
      'Cet objectif et son suivi de progression seront supprimés. Vous pouvez en créer un nouveau à tout moment.';

  @override
  String get goalEditorSave => 'Enregistrer';

  @override
  String goalEditorDeleteFailed(String error) {
    return 'Impossible de supprimer l\'objectif : $error';
  }

  @override
  String goalEditorSaveFailed(String error) {
    return 'Impossible d\'enregistrer l\'objectif : $error';
  }

  @override
  String get goalEditorErrDistance => 'Distance : saisissez un nombre positif';

  @override
  String get goalEditorErrTime =>
      'Temps : saisissez un nombre de minutes positif';

  @override
  String get goalEditorErrPace => 'Allure : utilisez mm:ss (ex. 5:00)';

  @override
  String get goalEditorErrRuns => 'Courses : saisissez un entier positif';

  @override
  String get goalEditorErrNoTarget => 'Définissez au moins une cible';

  @override
  String get goalEditorSavedAnnounce => 'Objectif enregistré';

  @override
  String get goalEditorDeletedAnnounce => 'Objectif supprimé';

  @override
  String get eventFormTitle => 'Nouvel événement';

  @override
  String get eventFormTitleLabel => 'Titre';

  @override
  String get eventFormStartsAt => 'Commence le';

  @override
  String get eventFormDescriptionLabel => 'Description (facultatif)';

  @override
  String get eventFormMeetLabel => 'Point de rendez-vous (facultatif)';

  @override
  String get eventFormMeetHint => 'Parking du départ du sentier';

  @override
  String get eventFormDistanceLabel => 'Distance (km)';

  @override
  String get eventFormDurationLabel => 'Durée (min)';

  @override
  String get eventFormRecurrence => 'Récurrence';

  @override
  String get eventFormRecurOneOff => 'Unique';

  @override
  String get eventRecurrenceOneOff => 'Événement ponctuel';

  @override
  String get eventRecurrenceMonthly => 'Se répète chaque mois';

  @override
  String get eventRecurrenceWeekly => 'Chaque semaine';

  @override
  String get eventRecurrenceBiweekly => 'Toutes les deux semaines';

  @override
  String eventRecurrenceWithDays(String base, String days) {
    return '$base · $days';
  }

  @override
  String get eventRecurrenceDaySeparator => ', ';

  @override
  String get eventFormRecurWeekly => 'Hebdomadaire';

  @override
  String get eventFormRecurBiweekly => 'Bimensuel';

  @override
  String get eventFormRecurMonthly => 'Mensuel';

  @override
  String get eventFormCreate => 'Créer l\'événement';

  @override
  String get eventEditorCategory => 'Type d\'événement';

  @override
  String get eventEditorCatRun => 'Course en groupe';

  @override
  String get eventEditorCatCycle => 'Vélo';

  @override
  String get eventEditorCatClass => 'Cours';

  @override
  String get eventEditorCatSocial => 'Rencontre';

  @override
  String get eventEditorCategoryHint =>
      'Choisissez le type d\'événement — un cours ou une rencontre ignore l\'itinéraire, la distance, l\'allure et les résultats de course.';

  @override
  String get eventEditorMembersOnlyToggle => 'Réservé aux membres';

  @override
  String get eventEditorMembersOnlyHint =>
      'Seuls les membres du club peuvent voir cet événement ; il n\'apparaîtra pas dans la découverte publique.';

  @override
  String get eventEditorDiscipline => 'Discipline';

  @override
  String get eventEditorDisciplinePlaceholder =>
      'ex. yoga Vinyasa, Pilates, mobilité';

  @override
  String get clubFormTitle => 'Nouveau club';

  @override
  String get clubFormNameLabel => 'Nom';

  @override
  String get clubFormDescriptionLabel => 'Description (facultatif)';

  @override
  String get clubFormLocationLabel => 'Lieu (facultatif)';

  @override
  String get clubFormLocationHint => 'Édimbourg, R.-U.';

  @override
  String get clubFormPublic => 'Public';

  @override
  String get clubFormPrivate => 'Privé';

  @override
  String get clubFormJoinPolicy => 'Politique d\'adhésion';

  @override
  String get clubFormJoinOpen => 'Ouvert — tout le monde rejoint';

  @override
  String get clubFormJoinRequest => 'Demande — les admins approuvent';

  @override
  String get clubFormJoinInvite => 'Sur invitation';

  @override
  String get clubFormCreate => 'Créer';

  @override
  String get clubFormErrName => 'Donnez un nom au club.';

  @override
  String get clubFormErrSlug =>
      'Le nom doit contenir au moins une lettre ou un chiffre.';

  @override
  String get eventFormErrTitle => 'Donnez un titre à l\'événement.';

  @override
  String get clubFormErrUnreachable =>
      'Impossible de joindre le serveur pour le moment. Vérifiez votre connexion ou connectez-vous, puis réessayez.';

  @override
  String get clubFormPlaceUnavailable =>
      'Le lieu n\'a pas pu être recherché sur la carte pour le moment. Vous pouvez quand même créer le club : on le trouvera par son nom ou par le lieu saisi, mais pas en cherchant par région.';

  @override
  String get clubFormPlaceUnavailableEdit =>
      'Le lieu n\'a pas pu être recherché sur la carte pour le moment. Vous pouvez quand même enregistrer le club : on le trouvera par son nom ou par le lieu saisi, mais pas en cherchant par région.';

  @override
  String get clubFormCreateAnyway => 'Créer quand même';

  @override
  String get clubFormSaveAnyway => 'Enregistrer quand même';

  @override
  String get reportReasonSpam => 'Spam';

  @override
  String get reportReasonHarassment => 'Harcèlement ou abus';

  @override
  String get reportReasonInappropriate => 'Contenu inapproprié';

  @override
  String get reportReasonImpersonation => 'Usurpation d\'identité';

  @override
  String get reportReasonOther => 'Autre';

  @override
  String get reportSuccess =>
      'Signalement envoyé — merci de l\'avoir signalé pour examen.';

  @override
  String get reportTitleUser => 'Signaler l\'utilisateur';

  @override
  String get reportTitleClub => 'Signaler le club';

  @override
  String get reportTitleRoute => 'Signaler l\'itinéraire';

  @override
  String get reportTitleComment => 'Signaler le commentaire';

  @override
  String get reportTitlePost => 'Signaler la publication';

  @override
  String get reportTitleRun => 'Signaler la course';

  @override
  String get reportTitleReview => 'Signaler l\'avis';

  @override
  String get reportTitleMessage => 'Signaler le message';

  @override
  String get reportTitleGroupInvite => 'Signaler l\'invitation de groupe';

  @override
  String get reportTitleEvent => 'Signaler l\'événement';

  @override
  String get reportTitleContent => 'Signaler le contenu';

  @override
  String get reportDisclaimer =>
      'Votre signalement est transmis à un modérateur. Les faux signalements sont aussi examinés — ne signalez que les contenus qui enfreignent nos règles de la communauté.';

  @override
  String get reportReason => 'Motif';

  @override
  String get reportNotesLabel => 'Notes (facultatif)';

  @override
  String get reportCancel => 'Annuler';

  @override
  String get reportSubmit => 'Envoyer le signalement';

  @override
  String get reportErrDuplicate =>
      'Vous avez déjà un signalement en attente concernant ce contenu.';

  @override
  String gearBackfillTitle(String gear) {
    return 'Associer les courses passées à $gear ?';
  }

  @override
  String gearBackfillBody(int count, String activity) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count activités de $activity',
      one: '$count activité de $activity',
    );
    return 'Nous avons trouvé $_temp0 depuis l\'achat de cet équipement. Décochez celles pour lesquelles il n\'a pas servi.';
  }

  @override
  String get gearBackfillActivityCycling => 'vélo';

  @override
  String get gearBackfillActivityRunning => 'course';

  @override
  String get gearBackfillSelectNone => 'Tout désélectionner';

  @override
  String get gearBackfillSelectAll => 'Tout sélectionner';

  @override
  String gearBackfillSelectedCount(int selected, int total) {
    return '$selected sur $total';
  }

  @override
  String get gearBackfillSkip => 'Ignorer';

  @override
  String get gearBackfillAttaching => 'Association…';

  @override
  String gearBackfillAttach(int count) {
    return 'Associer $count';
  }

  @override
  String gearBackfillAttachError(String error) {
    return 'Échec de l\'association : $error';
  }

  @override
  String get workoutEditTitle => 'Modifier la séance';

  @override
  String get workoutEditKindLabel => 'Type';

  @override
  String workoutEditDistanceLabel(String unit) {
    return 'Distance cible ($unit)';
  }

  @override
  String get workoutEditDistanceHint => 'ex. 8.0';

  @override
  String workoutEditPaceLabel(String unit) {
    return 'Allure cible (mm:ss /$unit)';
  }

  @override
  String get workoutEditPaceHint => 'ex. 5:30';

  @override
  String get workoutEditRpeFromLabel => 'Effort à partir de (1–10)';

  @override
  String get workoutEditRpeToLabel => 'Effort jusqu\'à (1–10)';

  @override
  String get workoutEditRpeHint =>
      'Le ressenti visé, de 1 (très facile) à 10 (à fond). Une borne peut rester vide : 3 à 4 correspond à un footing où l\'on peut parler.';

  @override
  String get workoutEditHrFromLabel => 'Fréquence cardiaque à partir de (bpm)';

  @override
  String get workoutEditHrToLabel => 'Fréquence cardiaque jusqu\'à (bpm)';

  @override
  String get workoutEditHrHint =>
      'Laissez la borne basse vide pour un plafond, par exemple 125. La fréquence cardiaque est une donnée de santé : une cible demande le consentement aux données de santé du coureur.';

  @override
  String workoutEditErrRangeBounds(int min, int max) {
    return 'Utilisez des nombres entiers de $min à $max.';
  }

  @override
  String get workoutEditErrRangeReversed =>
      'Le premier nombre ne peut pas dépasser le second.';

  @override
  String get workoutEditErrHrNeedsConsent =>
      'Une cible de fréquence cardiaque demande le consentement aux données de santé du coureur. Effacez-la, ou demandez-lui de donner son consentement dans ses réglages.';

  @override
  String get workoutEditNotesLabel => 'Notes';

  @override
  String get workoutEditRaceNameLabel => 'Nom de l\'épreuve';

  @override
  String get workoutEditRacePriorityLabel => 'Priorité de l\'épreuve';

  @override
  String get workoutEditRacePriorityAuto => 'Automatique';

  @override
  String get workoutEditRacePriorityHint =>
      'Une épreuve A est celle pour laquelle le plan atteint son pic de forme. Une épreuve B est une épreuve de préparation courue à fond ; une épreuve C est courue à l\'entraînement. Les épreuves B et C ont leur propre compte à rebours sans changer l\'objectif du plan.';

  @override
  String get racePriorityOptionA => 'A — épreuve objectif';

  @override
  String get racePriorityOptionB => 'B — épreuve de préparation';

  @override
  String get racePriorityOptionC => 'C — épreuve d\'entraînement';

  @override
  String get workoutEditRaceGoalTimeLabel => 'Temps visé';

  @override
  String get workoutEditRaceGoalTimeHint => 'ex. 6:30:00';

  @override
  String get workoutEditErrRaceGoalTime =>
      'Le temps visé doit être au format 6:30:00';

  @override
  String get workoutEditSave => 'Enregistrer';

  @override
  String workoutEditErrDistance(String unit) {
    return 'Saisissez une distance positive en $unit';
  }

  @override
  String get workoutEditErrPace => 'L\'allure doit ressembler à 5:30';

  @override
  String workoutEditSaveError(String error) {
    return 'Échec de l\'enregistrement : $error';
  }

  @override
  String upcomingEventBadge(String relative) {
    return 'INSCRIT · $relative';
  }

  @override
  String get upcomingEventStartingNow => 'Commence maintenant';

  @override
  String upcomingEventInMinutes(int count) {
    return 'Dans $count min';
  }

  @override
  String upcomingEventInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Dans $count heures',
      one: 'Dans $count heure',
    );
    return '$_temp0';
  }

  @override
  String get upcomingEventTomorrow => 'Demain';

  @override
  String upcomingEventInDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Dans $count jours',
      one: 'Dans $count jour',
    );
    return '$_temp0';
  }

  @override
  String get todaysWorkoutDone => 'FAIT AUJOURD\'HUI';

  @override
  String get todaysWorkoutToday => 'SÉANCE DU JOUR';

  @override
  String todaysWorkoutAtPace(String pace) {
    return '@ $pace';
  }

  @override
  String get errorStateRetry => 'Réessayer';

  @override
  String get shareCardRunTitle => 'Partager la course';

  @override
  String get shareCardExport => 'Exporter';

  @override
  String get shareCardExportGpxNote =>
      'Se réimporte comme itinéraire, pas comme course';

  @override
  String get shareCardShareLink => 'Partager le lien';

  @override
  String get shareCardMark => 'Afficher le logo Threkir';

  @override
  String get shareCardImage => 'Image';

  @override
  String get shareCardStatDistance => 'Distance';

  @override
  String get shareCardStatTime => 'Temps';

  @override
  String get shareCardStatPace => 'Allure';

  @override
  String get shareCardStatSpeed => 'Vitesse';

  @override
  String get shareCardBrandRun => 'Threkir';

  @override
  String get shareCardImageError => 'Impossible de créer l\'image de partage';

  @override
  String get shareCardFileError => 'Impossible d\'exporter le fichier';

  @override
  String get shareCardStyleCard => 'Carte avec trace';

  @override
  String get shareCardStylePhoto => 'Photo';

  @override
  String get shareCardStyleSticker => 'Sticker';

  @override
  String get shareCardPickPhoto => 'Choisir une photo';

  @override
  String get shareCardChangePhoto => 'Changer de photo';

  @override
  String get shareCardPlacementLabel => 'Position des statistiques';

  @override
  String get shareCardPlacementHint =>
      'Faites glisser les statistiques pour les déplacer, pincez pour les redimensionner, touchez deux fois pour les remettre en place.';

  @override
  String get shareCardPlacementReset => 'Réinitialiser la position';

  @override
  String get shareCardPhotoError => 'Impossible d\'ouvrir cette photo';

  @override
  String get shareCardStickerHint =>
      'Fond transparent. Enregistrez-le, puis ajoutez-le comme sticker à une story ou une photo.';

  @override
  String get shareCardLayout => 'Mise en page';

  @override
  String get shareCardLayoutStack => 'Empilé';

  @override
  String get shareCardLayoutRoute => 'Trace';

  @override
  String get shareCardLayoutStrip => 'Bandeau';

  @override
  String get shareCardLayoutHero => 'Grand chiffre';

  @override
  String get shareCardInk => 'Couleur';

  @override
  String get shareCardInkLight => 'Blanc';

  @override
  String get shareCardInkDark => 'Noir';

  @override
  String get shareCardInkBrand => 'Corail';

  @override
  String get shareCardAspect => 'Format';

  @override
  String get shareCardAspectStory => 'Story 9:16';

  @override
  String get shareCardAspectPost => 'Publication 4:5';

  @override
  String get shareCardStats => 'Statistiques';

  @override
  String get shareCardStatClimb => 'Dénivelé';

  @override
  String get shareCardStatHeartRate => 'FC moy.';

  @override
  String get shareCardSave => 'Enregistrer dans Photos';

  @override
  String get shareCardSaved => 'Enregistrée dans vos photos';

  @override
  String get shareCardSaveError => 'Impossible d\'enregistrer l\'image';

  @override
  String get shareCardSaveDenied =>
      'Autorisez l\'accès aux photos dans les Réglages pour enregistrer des images';

  @override
  String get shareCardPreviewLabel => 'Aperçu de l\'image de partage';

  @override
  String get shareCardRouteTitle => 'Partager l\'itinéraire';

  @override
  String get shareCardRouteShareImage => 'Partager l\'image';

  @override
  String get shareCardRouteCapturing => 'Capture…';

  @override
  String get shareCardRouteStatDistance => 'Distance';

  @override
  String get shareCardRouteStatClimb => 'Dénivelé';

  @override
  String get billingToday => 'aujourd\'hui';

  @override
  String get billingYesterday => 'hier';

  @override
  String billingDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'il y a $count jours',
      one: 'il y a $count jour',
    );
    return '$_temp0';
  }

  @override
  String billingRenewalFailed(String relative) {
    return 'Le renouvellement Pro a échoué $relative.';
  }

  @override
  String get billingRenewalBody =>
      'Mettez à jour votre carte, sinon vous repasserez en Free.';

  @override
  String get billingManage => 'Gérer';

  @override
  String get planCalendarPrevMonth => 'Mois précédent';

  @override
  String get planCalendarNextMonth => 'Mois suivant';

  @override
  String runGearChipsLoadError(String error) {
    return 'Échec du chargement de l\'équipement : $error';
  }

  @override
  String get runGearChipsLoadFailed => 'Impossible de charger l\'équipement.';

  @override
  String get runGearChipsPickerTitle =>
      'Marquer l\'équipement utilisé sur cette course';

  @override
  String get runGearChipsEmpty =>
      'Vous n\'avez pas encore enregistré d\'équipement.';

  @override
  String get runGearChipsCancel => 'Annuler';

  @override
  String get runGearChipsSave => 'Enregistrer';

  @override
  String get runGearChipsTag => '+ Marquer l\'équipement';

  @override
  String get runGearChipsEdit => 'Modifier';

  @override
  String runGearChipsSaveError(String error) {
    return 'Échec de l\'enregistrement : $error';
  }

  @override
  String get gearFormTitleEdit => 'Modifier l\'équipement';

  @override
  String get gearFormTitleAddShoes => 'Ajouter des chaussures';

  @override
  String get gearFormTitleAddBike => 'Ajouter un vélo';

  @override
  String get gearFormNameLabel => 'Nom';

  @override
  String get gearFormNameHint => 'Pegasus 39';

  @override
  String get gearFormBrandLabel => 'Marque';

  @override
  String get gearFormModelLabel => 'Modèle';

  @override
  String get gearFormBoughtLabel => 'Acheté';

  @override
  String get gearFormBoughtPick => 'Touchez pour choisir';

  @override
  String gearFormRetireAt(String unit) {
    return 'Remplacer à ($unit)';
  }

  @override
  String get gearFormRetireHint => '500';

  @override
  String get gearFormNotesLabel => 'Notes';

  @override
  String get gearFormSaving => 'Enregistrement…';

  @override
  String get gearFormSave => 'Enregistrer';

  @override
  String get gearFormAdd => 'Ajouter';

  @override
  String gearFormSaveError(String error) {
    return 'Échec de l\'enregistrement : $error';
  }

  @override
  String get gearWearLogHeading => 'Journal d\'usure';

  @override
  String get gearWearLogHint =>
      'Notez comment cet équipement vieillit — semelle extérieure usée, amorti mort, tige effilochée.';

  @override
  String get gearWearLogEmpty => 'Aucune observation d\'usure pour l\'instant.';

  @override
  String get gearWearLogLoadFailed =>
      'Impossible de charger ce journal d\'usure.';

  @override
  String get gearWearLogAddNote => 'Observation';

  @override
  String get gearWearLogNoteHint =>
      'ex. crampons de la semelle lissés au talon';

  @override
  String get gearWearLogArea => 'Zone';

  @override
  String get gearWearLogAreaNone => '—';

  @override
  String get gearWearLogAreaOutsole => 'Semelle extérieure';

  @override
  String get gearWearLogAreaMidsole => 'Amorti';

  @override
  String get gearWearLogAreaUpper => 'Tige';

  @override
  String get gearWearLogAreaOther => 'Autre';

  @override
  String get gearWearLogAdd => 'Ajouter une observation';

  @override
  String get gearWearLogAdding => 'Ajout…';

  @override
  String get gearWearLogDelete => 'Supprimer l\'observation';

  @override
  String gearWearLogAddError(String error) {
    return 'Impossible d\'ajouter l\'observation : $error';
  }

  @override
  String gearWearLogDeleteError(String error) {
    return 'Impossible de supprimer l\'observation : $error';
  }

  @override
  String get notificationBellTooltip => 'Notifications';

  @override
  String notificationBellUnread(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Notifications, $count non lues',
      one: 'Notifications, $count non lue',
    );
    return '$_temp0';
  }

  @override
  String get liveRunMapWaitingGps => 'En attente du GPS…';

  @override
  String get liveRunMapApproximateLocation =>
      'La position exacte est désactivée — la carte ne peut pas afficher où vous êtes';

  @override
  String get liveRunMapIndoor =>
      'Course en intérieur : ni carte ni distance GPS';

  @override
  String get liveRunMapRecentre => 'Recentrer sur ma position';

  @override
  String get liveRunMapFollowRunner => 'Revenir au coureur';

  @override
  String get liveRunMapFollowStopped => 'La carte ne suit plus la position';

  @override
  String get liveRunMapWholeRoute => 'Afficher tout l\'itinéraire';

  @override
  String get liveRunMapHeadingUp => 'Direction en haut';

  @override
  String get ttsRunStarted => 'Course démarrée';

  @override
  String ttsRunComplete(String distance, int mins) {
    String _temp0 = intl.Intl.pluralLogic(
      mins,
      locale: localeName,
      other: '$mins minutes',
      one: '$mins minute',
    );
    return 'Course terminée. $distance en $_temp0.';
  }

  @override
  String get ttsOffRoute => 'Hors itinéraire';

  @override
  String get ttsPaceAlertFast => 'Accélérez';

  @override
  String get ttsPaceAlertSlow => 'Ralentissez';

  @override
  String get ttsWorkoutComplete => 'Séance terminée. Beau travail.';

  @override
  String get ttsStepHalfway => 'Mi-parcours de cette répétition';

  @override
  String get ttsStepLastFifty => 'Plus que cinquante mètres';

  @override
  String get ttsStepLastFiftyYards => 'Plus que cinquante yards';

  @override
  String get ttsStepLastTenSeconds => 'Plus que dix secondes';

  @override
  String ttsPaceDriftAheadKm(int delta) {
    String _temp0 = intl.Intl.pluralLogic(
      delta,
      locale: localeName,
      other: '$delta secondes',
      one: '$delta seconde',
    );
    return 'Relâchez un peu — $_temp0 par kilomètre trop rapide.';
  }

  @override
  String ttsPaceDriftAheadMi(int delta) {
    String _temp0 = intl.Intl.pluralLogic(
      delta,
      locale: localeName,
      other: '$delta secondes',
      one: '$delta seconde',
    );
    return 'Relâchez un peu — $_temp0 par mile trop rapide.';
  }

  @override
  String ttsPaceDriftBehindKm(int delta) {
    String _temp0 = intl.Intl.pluralLogic(
      delta,
      locale: localeName,
      other: '$delta secondes',
      one: '$delta seconde',
    );
    return 'Accélérez un peu — $_temp0 par kilomètre trop lent.';
  }

  @override
  String ttsPaceDriftBehindMi(int delta) {
    String _temp0 = intl.Intl.pluralLogic(
      delta,
      locale: localeName,
      other: '$delta secondes',
      one: '$delta seconde',
    );
    return 'Accélérez un peu — $_temp0 par mile trop lent.';
  }

  @override
  String ttsSpeedKm(String value) {
    return 'Vitesse, $value kilomètres heure';
  }

  @override
  String ttsSpeedMi(String value) {
    return 'Vitesse, $value miles à l\'heure';
  }

  @override
  String ttsPaceKm(int min, int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      min,
      locale: localeName,
      other: '$min minutes',
      one: '$min minute',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return 'Allure, $_temp0 $_temp1 au kilomètre';
  }

  @override
  String ttsPaceMi(int min, int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      min,
      locale: localeName,
      other: '$min minutes',
      one: '$min minute',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return 'Allure, $_temp0 $_temp1 au mile';
  }

  @override
  String ttsDistanceKm(String value) {
    return '$value kilomètres';
  }

  @override
  String ttsDistanceWholeKm(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count kilomètres',
      one: '$count kilomètre',
    );
    return '$_temp0';
  }

  @override
  String ttsDistanceMetres(int value) {
    String _temp0 = intl.Intl.pluralLogic(
      value,
      locale: localeName,
      other: '$value mètres',
      one: '$value mètre',
    );
    return '$_temp0';
  }

  @override
  String ttsDistanceWholeMiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count miles',
      one: '$count mile',
    );
    return '$_temp0';
  }

  @override
  String ttsDistanceMiles(String value) {
    return '$value miles';
  }

  @override
  String ttsDistanceYards(int value) {
    String _temp0 = intl.Intl.pluralLogic(
      value,
      locale: localeName,
      other: '$value yards',
      one: '$value yard',
    );
    return '$_temp0';
  }

  @override
  String ttsSplit(String count, String unit, String tail) {
    return '$count $unit. $tail';
  }

  @override
  String ttsSplitAverage(String count, String unit, String tail) {
    return '$count $unit. Moyenne $tail';
  }

  @override
  String ttsSplitBoth(String count, String unit, String tail, String avgTail) {
    return '$count $unit. $tail. Moyenne $avgTail';
  }

  @override
  String get ttsStepWarmup => 'Échauffement';

  @override
  String get ttsStepRecovery => 'Récupération';

  @override
  String get ttsStepSteady => 'Allure régulière';

  @override
  String get ttsStepCooldown => 'Retour au calme';

  @override
  String get ttsStepWarmupWalk => 'Marche d\'échauffement';

  @override
  String get ttsStepCooldownWalk => 'Marche de retour au calme';

  @override
  String get ttsStepRep => 'Répétition';

  @override
  String get ttsStepRun => 'Course';

  @override
  String get ttsStepWalk => 'Marche';

  @override
  String ttsStepRepOf(int index, int total) {
    return 'Répétition $index sur $total';
  }

  @override
  String ttsStepRunOf(int index, int total) {
    return 'Course $index sur $total';
  }

  @override
  String ttsStepWalkOf(int index, int total) {
    return 'Marche $index sur $total';
  }

  @override
  String ttsStepPaceKm(int min, int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      min,
      locale: localeName,
      other: '$min minutes',
      one: '$min minute',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return '$_temp0 $_temp1 au kilomètre';
  }

  @override
  String ttsStepPaceKmWhole(int min) {
    String _temp0 = intl.Intl.pluralLogic(
      min,
      locale: localeName,
      other: '$min minutes',
      one: '$min minute',
    );
    return '$_temp0 au kilomètre';
  }

  @override
  String ttsStepPaceMi(int min, int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      min,
      locale: localeName,
      other: '$min minutes',
      one: '$min minute',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return '$_temp0 $_temp1 au mile';
  }

  @override
  String ttsStepPaceMiWhole(int min) {
    String _temp0 = intl.Intl.pluralLogic(
      min,
      locale: localeName,
      other: '$min minutes',
      one: '$min minute',
    );
    return '$_temp0 au mile';
  }

  @override
  String ttsDurationSeconds(int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return '$_temp0';
  }

  @override
  String ttsDurationMinutes(int min) {
    String _temp0 = intl.Intl.pluralLogic(
      min,
      locale: localeName,
      other: '$min minutes',
      one: '$min minute',
    );
    return '$_temp0';
  }

  @override
  String ttsDurationMinutesSeconds(String minutes, int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return '$minutes $_temp0';
  }

  @override
  String ttsStepDuration(String intro, String duration) {
    return '$intro. $duration.';
  }

  @override
  String ttsStepDistance(String intro, String distance) {
    return '$intro. $distance.';
  }

  @override
  String ttsStepDistancePace(String intro, String distance, String pace) {
    return '$intro. $distance à $pace.';
  }

  @override
  String get guidedEasy30Title => 'Course tranquille de 30 minutes';

  @override
  String get guidedEasy30Subtitle => 'Voix du coach · 30 min · effort facile';

  @override
  String get guidedEasy30Description =>
      'Une course détendue à allure de conversation, pour un jour de récupération ou simplement pour se vider la tête. Le coach intervient toutes les cinq minutes avec un petit encouragement.';

  @override
  String get guidedEasy30Cue0 =>
      'C\'est parti. Commencez tranquillement — c\'est votre allure de récupération.';

  @override
  String get guidedEasy30Cue1 =>
      'Cinq minutes. Relâchez les épaules. Restez à allure de conversation.';

  @override
  String get guidedEasy30Cue2 =>
      'Dix minutes. Vérifiez la cadence — pieds rapides, foulée légère.';

  @override
  String get guidedEasy30Cue3 =>
      'Mi-parcours. Vous devez encore pouvoir parler en courant.';

  @override
  String get guidedEasy30Cue4 =>
      'Vingt minutes. Surveillez votre respiration — inspiration lente par le nez, expiration par la bouche.';

  @override
  String get guidedEasy30Cue5 =>
      'Encore cinq minutes. Restez détendu. N\'accélérez pas.';

  @override
  String get guidedEasy30Cue6 => 'Plus qu\'une minute. Terminez en douceur.';

  @override
  String get guidedEasy30Cue7 =>
      'Terminé. Marchez une minute pour récupérer. Beau travail.';

  @override
  String get guidedTempo25Title => 'Développement de tempo de 25 minutes';

  @override
  String get guidedTempo25Subtitle => 'Voix du coach · 25 min · 5-15-5';

  @override
  String get guidedTempo25Description =>
      'Cinq minutes d\'échauffement facile, quinze minutes au tempo (confortablement difficile), cinq minutes de retour au calme. La séance de tempo hebdomadaire de base.';

  @override
  String get guidedTempo25Cue0 =>
      'Échauffement. Cinq minutes tranquilles — réveillez les jambes.';

  @override
  String get guidedTempo25Cue1 =>
      'Plus qu\'une minute d\'échauffement. Augmentez la cadence.';

  @override
  String get guidedTempo25Cue2 =>
      'Passez au tempo. Confortablement difficile. Comme un effort de 10 km en compétition.';

  @override
  String get guidedTempo25Cue3 =>
      'Cinq minutes au tempo. Fort mais maîtrisé. Gardez le rythme.';

  @override
  String get guidedTempo25Cue4 =>
      'Dix minutes de tempo faites. Tenez l\'allure.';

  @override
  String get guidedTempo25Cue5 =>
      'Plus que deux minutes au tempo. Restez fluide.';

  @override
  String get guidedTempo25Cue6 =>
      'Relâchez. Cinq minutes tranquilles pour récupérer.';

  @override
  String get guidedTempo25Cue7 =>
      'Plus que deux minutes. Faites redescendre la fréquence cardiaque.';

  @override
  String get guidedTempo25Cue8 =>
      'Terminé. Marchez et étirez-vous. Excellent travail.';

  @override
  String get guidedFirst15Title => 'Débutant : 15 minutes course/marche';

  @override
  String get guidedFirst15Subtitle =>
      'Voix du coach · 15 min · intervalles course/marche';

  @override
  String get guidedFirst15Description =>
      'Nouveau dans la course ? Trois séries d\'une minute de course et une minute de marche, plus un échauffement et un retour au calme. Une mise en route en douceur ; tout le monde commence ici.';

  @override
  String get guidedFirst15Cue0 =>
      'Commencez par trois minutes de marche rapide pour vous échauffer.';

  @override
  String get guidedFirst15Cue1 =>
      'Passez à une minute de course facile. Allure de conversation.';

  @override
  String get guidedFirst15Cue2 => 'Marchez une minute.';

  @override
  String get guidedFirst15Cue3 => 'Courez une minute.';

  @override
  String get guidedFirst15Cue4 => 'Marchez une minute.';

  @override
  String get guidedFirst15Cue5 => 'Courez une minute.';

  @override
  String get guidedFirst15Cue6 => 'Marchez une minute.';

  @override
  String get guidedFirst15Cue7 => 'Courez une minute — la dernière.';

  @override
  String get guidedFirst15Cue8 =>
      'Revenez à la marche. Cinq minutes de retour au calme.';

  @override
  String get guidedFirst15Cue9 =>
      'Plus qu\'une minute. Marchez tranquillement.';

  @override
  String get guidedFirst15Cue10 =>
      'Terminé. C\'était une vraie course. Revenez vite courir.';

  @override
  String guidedRunMinutesBadge(int minutes) {
    return '$minutes min';
  }

  @override
  String guidedRunCueCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count consignes sur la course',
      one: '$count consigne sur la course',
    );
    return '$_temp0';
  }

  @override
  String get guidedRunFullScript => 'LE SCRIPT COMPLET';

  @override
  String get guidedRunPreviewCue => 'Écouter la consigne';

  @override
  String guidedRunPreviewError(String error) {
    return 'Impossible d\'écouter : $error';
  }

  @override
  String get ttsSplitUnitKilometre => 'kilomètre';

  @override
  String get ttsSplitUnitKilometres => 'kilomètres';

  @override
  String get ttsSplitUnitMile => 'mile';

  @override
  String get ttsSplitUnitMiles => 'miles';

  @override
  String get workoutKindEasy => 'Facile';

  @override
  String get workoutKindLong => 'Sortie longue';

  @override
  String get workoutKindRecovery => 'Récupération';

  @override
  String get workoutKindTempo => 'Tempo';

  @override
  String get workoutKindInterval => 'Fractionné';

  @override
  String get workoutKindMarathonPace => 'Allure marathon';

  @override
  String get workoutKindWalkRun => 'Marche-course';

  @override
  String get workoutKindRace => 'Épreuve';

  @override
  String get workoutKindRest => 'Repos';

  @override
  String get planPhaseBase => 'Base';

  @override
  String get planPhaseBuild => 'Développement';

  @override
  String get planPhasePeak => 'Pic';

  @override
  String get planPhaseTaper => 'Affûtage';

  @override
  String get planPhaseRace => 'Semaine de l\'épreuve';

  @override
  String get planPhaseGraduation => 'Semaine de fin de programme';

  @override
  String get runBackgroundLocationNudgeTitle =>
      'Autoriser la localisation en permanence';

  @override
  String get runBackgroundLocationNudgeBody =>
      'Android n\'a autorisé la localisation que lorsque l\'application est ouverte. Pour une distance précise lorsque votre écran est éteint, réglez l\'accès à la localisation sur « Toujours autoriser » dans les Réglages. Vous pouvez démarrer quand même — l\'enregistrement fonctionne tant que l\'application est à l\'écran.';

  @override
  String get runBatteryOptHintTitle =>
      'Maintenir l\'enregistrement actif en arrière-plan';

  @override
  String get runBatteryOptHintBody =>
      'Certains téléphones (Samsung, Xiaomi, OnePlus et d\'autres) mettent les applications en veille pour économiser la batterie, ce qui peut interrompre l\'enregistrement d\'une longue course lorsque votre écran est éteint. Par précaution, excluez cette application de l\'optimisation de la batterie dans les paramètres du téléphone. Votre course sera enregistrée dans tous les cas — cela empêche simplement le système de l\'interrompre.';

  @override
  String shareCardCaption(Object title, Object distance, Object duration) {
    return '$title — $distance en $duration';
  }

  @override
  String get settingsBackendNotConfigured => 'Backend non configuré';

  @override
  String get settingsDevicesSignedOutSubtitle =>
      'Connectez-vous pour voir où vous êtes connecté';

  @override
  String get verifiedClubTooltip => 'Club officiel vérifié';

  @override
  String get officialBadgeLabel => 'Officiel';

  @override
  String get officialBadgeTooltip =>
      'Officiel : publié par un organisateur vérifié';

  @override
  String get officialBadgeParkCourseLabel => 'Parcours officiel Threkir';

  @override
  String get officialBadgeParkCourseTooltip =>
      'Parcours officiel Threkir : publié par Threkir, pas par le parc';

  @override
  String get raceDistance5k => '5 km';

  @override
  String get raceDistance10k => '10 km';

  @override
  String get raceDistanceHalfMarathon => 'Semi-marathon';

  @override
  String get raceDistanceMarathon => 'Marathon';

  @override
  String get settingsTabAccountSubtitle =>
      'Connexion, profil, import et sauvegarde, suppression du compte';

  @override
  String get settingsTabIntegrationsSubtitle =>
      'Strava, calendrier des épreuves, ceinture cardio, tapis de course, montre';

  @override
  String get settingsTabDevicesSubtitle =>
      'Où vous êtes connecté et les réglages par appareil — appairez une ceinture ou un tapis dans Intégrations';

  @override
  String get settingsTabGearSubtitle =>
      'Suivez chaussures + vélos et le kilométrage par article';

  @override
  String get settingsTabProSubtitle =>
      'S\'abonner, restaurer les achats, gérer la facturation';

  @override
  String get settingsTabAboutSubtitle =>
      'Version, mises à jour et documents juridiques';

  @override
  String periodSummaryWeekOf(Object date) {
    return 'Semaine du $date';
  }

  @override
  String periodShareRunCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count courses',
      one: '$count course',
    );
    return '$_temp0';
  }

  @override
  String periodShareAvgPace(Object pace) {
    return 'Allure moy. : $pace';
  }

  @override
  String get gymTitle => 'Muscu';

  @override
  String get gymLog => 'Enregistrer une séance';

  @override
  String get gymLogDescription => 'Vos exercices, séries et charges';

  @override
  String get gymUntitled => 'Séance sans titre';

  @override
  String get gymOfflineCached => 'Hors ligne – séances enregistrées affichées';

  @override
  String get gymEmptyTitle => 'Aucune séance de muscu';

  @override
  String get gymEmptyBody =>
      'Enregistrez une séance pour la suivre ici et alimenter votre charge d\'entraînement.';

  @override
  String get gymPrBadge => 'Record';

  @override
  String gymExercisesShort(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count exercices',
      one: '$count exercice',
    );
    return '$_temp0';
  }

  @override
  String gymVolumeShort(int volume) {
    return '$volume kg';
  }

  @override
  String get gymNotFound => 'Séance introuvable.';

  @override
  String get gymEdit => 'Modifier';

  @override
  String get gymDelete => 'Supprimer';

  @override
  String get gymPublic => 'Public';

  @override
  String get gymPrivate => 'Privé';

  @override
  String get gymMakePublic => 'Rendre public';

  @override
  String get gymMakePrivate => 'Rendre privé';

  @override
  String gymVisibilityFailed(Object error) {
    return 'Impossible de mettre à jour la visibilité : $error';
  }

  @override
  String gymDeleteFailed(Object error) {
    return 'Impossible de supprimer la séance : $error';
  }

  @override
  String get gymNotes => 'Notes';

  @override
  String get gymKg => 'kg';

  @override
  String get gymReps => 'Réps';

  @override
  String get gymRpe => 'RPE';

  @override
  String get gymDuration => 'Temps (s)';

  @override
  String gymDurationValue(String seconds) {
    return '${seconds}s';
  }

  @override
  String get gymDistance => 'Distance (m)';

  @override
  String gymDistanceValue(String metres) {
    return '$metres m';
  }

  @override
  String gymSetN(int n) {
    return 'Série $n';
  }

  @override
  String get gymPrWeight => 'Plus lourde';

  @override
  String get gymPrVolume => 'Meilleur volume';

  @override
  String get gymPrE1rm => 'Meilleur 1RM est.';

  @override
  String get gymRecordsLink => 'Records';

  @override
  String get gymRecordsTitle => 'Records personnels';

  @override
  String get gymRecordsSubtitle =>
      'Votre meilleure performance pour chaque exercice avec charge.';

  @override
  String get gymRecordsEmpty =>
      'Aucun exercice avec charge enregistré. Ajoutez un poids à une série pour suivre vos records.';

  @override
  String gymRecordsLastDone(String date) {
    return 'Dernier $date';
  }

  @override
  String gymRecordsSessions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count séances',
      one: '$count séance',
    );
    return '$_temp0';
  }

  @override
  String get gymExerciseBack => 'Retour aux records';

  @override
  String get gymOlderLoadFailed =>
      'Impossible de charger vos séances plus anciennes : les records ne sont donc pas affichés.';

  @override
  String get gymExerciseLoadError =>
      'Impossible de charger l\'historique de cet exercice.';

  @override
  String get gymWorkoutOpenFailed =>
      'Impossible d\'ouvrir cette séance. Vérifiez votre connexion et réessayez.';

  @override
  String get gymWorkoutGone => 'Cette séance a été supprimée.';

  @override
  String get gymExerciseEmpty => 'Aucun historique pour cet exercice.';

  @override
  String gymSinceFirstUp(String delta) {
    return '+$delta depuis la première séance';
  }

  @override
  String gymSinceFirstDown(String delta) {
    return '−$delta depuis la première séance';
  }

  @override
  String get gymSinceFirstFlat => 'aucun changement depuis la première séance';

  @override
  String gymDetailLastTime(String date) {
    return 'Dernière fois $date';
  }

  @override
  String get gymVolumeLabel => 'Volume';

  @override
  String get gymDeleteConfirmTitle => 'Supprimer la séance ?';

  @override
  String get gymDeleteConfirmBody =>
      'Cette action supprime définitivement la séance et ses séries.';

  @override
  String get gymDeleteUnsureBody => 'Cela supprime la séance et ses séries.';

  @override
  String get clubEventMembersOnly => 'Membres uniquement';

  @override
  String get clubEventLogAsWorkout => 'Enregistrer comme séance';

  @override
  String get clubEventLogAsWorkoutHint =>
      'Ajoutez ce cours à votre propre journal de muscu — vous pouvez ajuster les détails avant d\'enregistrer.';

  @override
  String get clubEventLogAsWorkoutSaved => 'Ajouté à votre journal de muscu';

  @override
  String get clubEventAddToCalendar => 'Ajouter au calendrier';

  @override
  String get clubEventAddOccurrenceToCalendar => 'Ajouter cette occurrence';

  @override
  String get clubEventAddSeriesToCalendar => 'Ajouter toute la série';

  @override
  String get clubEventCalendarUnavailable =>
      'Impossible d\'ouvrir votre application Calendrier.';

  @override
  String clubEventCalendarCancelledNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Votre calendrier ne peut pas ignorer les dates annulées : $count occurrences annulées apparaîtront quand même.',
      one:
          'Votre calendrier ne peut pas ignorer les dates annulées : $count occurrence annulée apparaîtra quand même.',
    );
    return '$_temp0';
  }

  @override
  String get clubEventDownloadCertificate => 'Certificat de finisher';

  @override
  String get clubEventCertificateShare => 'Enregistrer ou partager';

  @override
  String clubEventCertificateShareText(String event) {
    return 'J\'ai terminé $event !';
  }

  @override
  String get clubEventCertificateFailed =>
      'Impossible de générer le certificat. Veuillez réessayer.';

  @override
  String get clubEventCertificateHeading => 'Certificat de réussite';

  @override
  String get clubEventCertificateCertifies => 'Ceci certifie que';

  @override
  String get clubEventCertificateCompleted => 'a terminé';

  @override
  String get clubEventCertificateTime => 'Temps';

  @override
  String get clubEventCertificateDistance => 'Distance';

  @override
  String clubEventCertificatePlace(String place) {
    return '$place place';
  }

  @override
  String get gymEditorNewTitle => 'Nouvelle séance';

  @override
  String get gymEditorEditTitle => 'Modifier la séance';

  @override
  String get gymEditorTitleLabel => 'Titre (facultatif)';

  @override
  String get gymEditorTitlePlaceholder => 'ex. Jour push';

  @override
  String get gymEditorExerciseLabel => 'Nom de l\'exercice';

  @override
  String get gymEditorExercisePlaceholder => 'ex. Squat';

  @override
  String get gymEditorRemoveExercise => 'Supprimer l\'exercice';

  @override
  String get gymEditorRemoveSet => 'Supprimer la série';

  @override
  String get gymEditorAddSet => 'Ajouter une série';

  @override
  String get gymEditorAddExercise => 'Ajouter un exercice';

  @override
  String get gymEditorShare => 'Partager dans le fil';

  @override
  String get gymEditorSave => 'Enregistrer la séance';

  @override
  String get gymEditorNeedExercise =>
      'Ajoutez au moins un exercice avec un nom.';

  @override
  String get gymCatalogueBrowse => 'Parcourir le catalogue';

  @override
  String get gymCatalogueTitle => 'Catalogue d\'exercices';

  @override
  String get gymCatalogueSearchPlaceholder => 'Rechercher des exercices';

  @override
  String get gymCatalogueCategoryLabel => 'Catégorie';

  @override
  String get gymCatalogueEmpty => 'Aucun exercice ne correspond.';

  @override
  String get gymCatalogueUnavailable =>
      'Impossible de charger le catalogue d\'exercices, cette liste est peut-être incomplète.';

  @override
  String get gymCatalogueShadowsBuiltIn =>
      'Ajouté. Il remplace l\'exercice intégré du même nom.';

  @override
  String gymCatalogueOtherCategory(String name, String category) {
    return '« $name » est déjà dans le catalogue, dans $category.';
  }

  @override
  String get gymCatalogueCustomBadge => 'Perso';

  @override
  String gymCatalogueCreate(String name) {
    return 'Ajouter « $name » comme exercice personnalisé';
  }

  @override
  String get gymCatalogueCreateFailed => 'Impossible d\'ajouter cet exercice.';

  @override
  String get gymCatalogueCategoryAll => 'Tous';

  @override
  String get gymCatalogueCategoryChest => 'Pectoraux';

  @override
  String get gymCatalogueCategoryBack => 'Dos';

  @override
  String get gymCatalogueCategoryShoulders => 'Épaules';

  @override
  String get gymCatalogueCategoryLegs => 'Jambes';

  @override
  String get gymCatalogueCategoryArms => 'Bras';

  @override
  String get gymCatalogueCategoryCore => 'Gainage';

  @override
  String get gymCatalogueCategoryCardio => 'Cardio';

  @override
  String get gymCatalogueCategoryFullBody => 'Corps entier';

  @override
  String get gymCatalogueCategoryOther => 'Autre';

  @override
  String get gymSaveFailed => 'Impossible d\'enregistrer la séance.';

  @override
  String get gymRoutineLink => 'Routines';

  @override
  String get gymRoutineTitle => 'Routines';

  @override
  String get gymRoutineNew => 'Nouvelle routine';

  @override
  String get gymRoutineNewDescription =>
      'Une séance que vous pouvez réutiliser';

  @override
  String get gymRoutineBack => 'Retour aux routines';

  @override
  String get gymRoutineNotFound => 'Routine introuvable.';

  @override
  String gymRoutineExerciseCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count exercices',
      one: '$count exercice',
    );
    return '$_temp0';
  }

  @override
  String get gymRoutinePublishLabel => 'Publier dans un club';

  @override
  String get gymRoutinePublishPick => 'Choisir un club…';

  @override
  String get gymRoutinePublish => 'Publier';

  @override
  String get gymRoutinePublishSuccess => 'Routine publiée dans le club.';

  @override
  String get gymRoutinePublishFailed => 'Impossible de publier la routine.';

  @override
  String get gymRoutineHistoryTitle => 'Historique de la routine';

  @override
  String get gymRoutineHistoryRecent => 'Séances récentes';

  @override
  String gymRoutineHistoryLastDone(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Faite il y a $days jours',
      one: 'Faite hier',
      zero: 'Faite aujourd\'hui',
    );
    return '$_temp0';
  }

  @override
  String gymRoutineHistoryCompletedRate(int completed, int graded) {
    return '$completed sur $graded terminées';
  }

  @override
  String get gymRoutineHistoryVerdictUngraded => 'Non évaluée';

  @override
  String get gymRoutineHistoryLoadError =>
      'Impossible de charger l\'historique de cette routine.';

  @override
  String get gymRoutineClubTemplateBadge => 'Modèle du club';

  @override
  String get gymRoutinePublicBadge => 'Dans la bibliothèque publique';

  @override
  String get gymRoutinePublishPublicLabel => 'Bibliothèque publique';

  @override
  String get gymRoutinePublishPublic => 'Publier dans la bibliothèque publique';

  @override
  String get gymRoutineUnpublishPublic => 'Retirer de la bibliothèque publique';

  @override
  String get gymRoutinePublishPublicHint =>
      'Toute personne connectée peut prévisualiser et adopter cette routine. Les séances enregistrées restent privées.';

  @override
  String get gymRoutinePublishPublicSuccess =>
      'Routine publiée dans la bibliothèque publique.';

  @override
  String get gymRoutineUnpublishPublicSuccess =>
      'Routine retirée de la bibliothèque publique.';

  @override
  String get gymRoutinePublishPublicFailed =>
      'Impossible de modifier la visibilité publique.';

  @override
  String get gymLibraryLink => 'Bibliothèque';

  @override
  String get gymLibraryLinkDescription =>
      'Des routines partagées par d\'autres';

  @override
  String get gymLibraryTitle => 'Bibliothèque publique de routines';

  @override
  String get gymLibrarySearchHint => 'Rechercher des routines par nom';

  @override
  String get gymLibraryLoadError => 'Impossible de charger la bibliothèque.';

  @override
  String get gymLibraryEmpty => 'Aucune routine publiée pour l\'instant.';

  @override
  String gymLibraryEmptySearch(String query) {
    return 'Aucune routine ne correspond à « $query ».';
  }

  @override
  String gymLibraryByAuthor(String author) {
    return 'par $author';
  }

  @override
  String get gymLibraryAnonymous => 'un pratiquant';

  @override
  String get gymLibraryAdopt => 'Adopter dans mes routines';

  @override
  String get gymLibraryAdopting => 'Adoption…';

  @override
  String get gymLibraryAdopted => 'Ajoutée à mes routines';

  @override
  String get gymLibraryAdoptFailed => 'Impossible d\'adopter la routine.';

  @override
  String get gymLibraryAdoptedNotSynced =>
      'Ajoutée à vos routines. Elle y apparaîtra dès que ce téléphone sera synchronisé.';

  @override
  String get gymRoutineDelete => 'Supprimer';

  @override
  String get gymRoutineDeleteConfirmTitle => 'Supprimer la routine ?';

  @override
  String get gymRoutineDeleteConfirmBody =>
      'Cela supprime définitivement la routine. Les séances enregistrées ne sont pas affectées.';

  @override
  String get gymRoutineDeleteUnsureBody =>
      'Cela supprime la routine. Les séances enregistrées ne sont pas affectées.';

  @override
  String get gymRoutineDeleted => 'Routine supprimée';

  @override
  String get gymRoutineCreated => 'Routine enregistrée';

  @override
  String get gymRoutineSaveFailed => 'Impossible d\'enregistrer la routine.';

  @override
  String get gymRoutineEmptyTitle => 'Aucune routine';

  @override
  String get gymRoutineEmptyBody =>
      'Enregistrez une séance comme routine, ou créez-en une, pour la réutiliser.';

  @override
  String get gymRoutineTargetReps => 'Répétitions cibles';

  @override
  String gymRoutineTargetWeight(String unit) {
    return 'Charge cible ($unit)';
  }

  @override
  String get gymRoutineEditorNewTitle => 'Nouvelle routine';

  @override
  String get gymRoutineEditorTitleLabel => 'Nom de la routine';

  @override
  String get gymRoutineEditorTitlePlaceholder => 'ex. Jour poussée A';

  @override
  String get gymRoutineEditorNotesLabel => 'Notes (facultatif)';

  @override
  String get gymRoutineEditorSave => 'Enregistrer la routine';

  @override
  String get gymRoutineEditorNeedTitle => 'Donnez un nom à la routine.';

  @override
  String get gymRoutineEditorNeedExercise =>
      'Ajoutez au moins un exercice avec un nom.';

  @override
  String get gymRoutineEdit => 'Modifier';

  @override
  String get gymRoutineEditorEditTitle => 'Modifier la routine';

  @override
  String get gymRoutineEditorLoggedKept =>
      'Les entraînements déjà enregistrés avec cette routine restent exactement tels que vous les avez enregistrés.';

  @override
  String get gymRoutineEditorSharedNote =>
      'Cette routine est partagée : votre club, la bibliothèque publique et les cours qui la suivent afficheront vos modifications. Les copies déjà faites ne changent pas.';

  @override
  String get gymRoutineEditorNeedExerciseName =>
      'Donnez un nom à chaque exercice, ou supprimez-le.';

  @override
  String get gymRoutineEditorRepsRange =>
      'Une plage de répétitions doit aller du plus petit nombre au plus grand.';

  @override
  String get gymRoutineEditorMoveUp => 'Monter l\'exercice';

  @override
  String get gymRoutineEditorMoveDown => 'Descendre l\'exercice';

  @override
  String gymRoutineEditorMoved(int position, int total) {
    return 'Exercice déplacé en position $position sur $total.';
  }

  @override
  String get gymRoutineEditorChangedTitle =>
      'Cette routine a changé pendant que vous la modifiiez';

  @override
  String get gymRoutineEditorChangedBody =>
      'Elle a été enregistrée ailleurs, par une application connectée, sur un autre appareil ou dans un autre onglet, après que vous l\'avez ouverte. Votre saisie est conservée : enregistrez votre version par-dessus, ou chargez la plus récente et abandonnez vos modifications.';

  @override
  String get gymRoutineEditorGoneTitle =>
      'Cette routine a été supprimée pendant que vous la modifiiez';

  @override
  String get gymRoutineEditorGoneBody =>
      'Votre saisie est conservée. Vous pouvez l\'enregistrer comme nouvelle routine.';

  @override
  String get gymRoutineEditorSaveAsNew => 'Enregistrer comme nouvelle routine';

  @override
  String get gymRoutineEditorKeepMine => 'Enregistrer ma version par-dessus';

  @override
  String get gymRoutineEditorLoadNewer => 'Charger la version plus récente';

  @override
  String get gymRoutineEditorLoadNewerFailed =>
      'Impossible de charger la version plus récente. Vos modifications sont toujours là.';

  @override
  String gymRoutineEditorUnfinished(int sets) {
    String _temp0 = intl.Intl.pluralLogic(
      sets,
      locale: localeName,
      other: '$sets séries enregistrées',
      one: '$sets série enregistrée',
    );
    return 'Vous avez un entraînement inachevé avec cette routine, avec $_temp0. Terminez-le ou enregistrez-le tel quel avant de modifier la routine : un téléphone doté d\'une ancienne version de l\'application placerait ces séries sous les mauvais exercices.';
  }

  @override
  String get gymRoutineSaveAsRoutine => 'Enregistrer comme routine';

  @override
  String get gymRoutineRepeatLast => 'Répéter la dernière';

  @override
  String get gymRoutineTargetRepsMax => 'à';

  @override
  String get gymRoutineTargetDuration => 'Temps cible (s)';

  @override
  String get gymRoutineTargetDistance => 'Distance cible (m)';

  @override
  String get gymRoutineRestLabel => 'Repos (s)';

  @override
  String get gymRoutineSetType => 'Type de série';

  @override
  String get gymRoutineSetTypeWarmup => 'Échauffement';

  @override
  String get gymRoutineSetTypeWorking => 'Série de travail';

  @override
  String get gymRoutineSetTypeDropset => 'Drop set';

  @override
  String get gymRoutineSetTypeAmrap => 'AMRAP';

  @override
  String get gymRoutineSetTypeFailure => 'Jusqu\'à l\'échec';

  @override
  String get gymRoutineSetTypeBackoff => 'Back-off';

  @override
  String get gymRoutineModality => 'Mesuré en';

  @override
  String get gymRoutineModalityWeightReps => 'Poids × répétitions';

  @override
  String get gymRoutineModalityTime => 'Temps';

  @override
  String get gymRoutineModalityDistance => 'Distance';

  @override
  String get gymRoutineModalityBodyweightReps =>
      'Répétitions au poids du corps';

  @override
  String get gymRoutineSupersetToggle => 'Superset avec l\'exercice suivant';

  @override
  String gymRoutineSupersetBadge(int group) {
    return 'Superset $group';
  }

  @override
  String get gymRoutineAdvanced => 'Avancé';

  @override
  String get gymRoutineProgression => 'Progression';

  @override
  String get gymRoutineProgressionNone => 'Aucune';

  @override
  String get gymRoutineProgressionLinear => 'Linéaire';

  @override
  String get gymRoutineProgressionDoubleProgression => 'Double progression';

  @override
  String get gymRoutineProgressionFiveByFive => '5×5';

  @override
  String get gymRoutineProgressionPercentCycle => 'Cycle % du 1RM';

  @override
  String get gymRoutineProgressionRpeAutoreg => 'Autorégulation RPE';

  @override
  String gymRoutineProgressionIncrementLabel(String unit) {
    return 'Pas de poids ($unit)';
  }

  @override
  String get gymRoutineProgressionPercentLabel => '% du 1RM';

  @override
  String gymRoutineProgressionOneRmLabel(String unit) {
    return '1RM ($unit)';
  }

  @override
  String get gymRoutineProgressionTargetRpeLabel => 'RPE cible';

  @override
  String get gymRoutineNextTarget => 'Prochain objectif';

  @override
  String get gymRoutineNextTargetIncreaseWeight =>
      'Augmenter la charge la prochaine fois';

  @override
  String get gymRoutineNextTargetIncreaseReps =>
      'Augmenter les répétitions la prochaine fois';

  @override
  String get gymRoutineNextTargetHold => 'Maintenir — répéter cet objectif';

  @override
  String get gymRoutineNextTargetEstablishBaseline =>
      'Établir une base — définir le poids de départ';

  @override
  String get gymRoutineNextTargetDeload => 'Deload — réduire la charge';

  @override
  String gymRoutineNextTargetRepClimb(int from, int to) {
    return 'montée de répétitions $from→$to';
  }

  @override
  String get nutritionTitle => 'Nutrition';

  @override
  String get nutritionDayToday => 'Aujourd\'hui';

  @override
  String get nutritionDayBackfillHint =>
      'Tout ce que vous enregistrez ici est ajouté à ce jour.';

  @override
  String get nutritionDayLoadFailed =>
      'Impossible de charger les repas de ce jour.';

  @override
  String get nutritionMealNotLoaded => 'Non chargé';

  @override
  String get nutritionAmountHint =>
      '1 correspond à la quantité enregistrée. 2 correspond au double.';

  @override
  String get nutritionAmountLess => 'Moins';

  @override
  String get nutritionAmountMore => 'Plus';

  @override
  String get nutritionItemNameRequired => 'Saisissez le nom de l\'aliment.';

  @override
  String get nutritionRecentMoreHeading => 'Autres aliments récents';

  @override
  String nutritionSearchFound(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n aliments trouvés',
      one: '$n aliment trouvé',
    );
    return '$_temp0';
  }

  @override
  String nutritionDayTodayDate(String date) {
    return 'Aujourd\'hui, $date';
  }

  @override
  String get nutritionTotalsPartial =>
      'Les totaux ne comptent que les repas enregistrés sur ce téléphone.';

  @override
  String get nutritionWorkoutsLoadFailed =>
      'Impossible de charger les entraînements de ce jour. Vos objectifs de calories et d\'eau n\'en tiennent pas compte.';

  @override
  String nutritionDayGoalBreakdown(int base, int exercise) {
    return 'Objectif $base + $exercise kcal brûlées ce jour-là';
  }

  @override
  String nutritionDayTrendEnding(String date) {
    return '7 jours jusqu\'au $date';
  }

  @override
  String nutritionDayLogHeadingFor(String date) {
    return 'Enregistrer un aliment — $date';
  }

  @override
  String get nutritionLogFood => 'Enregistrer un aliment';

  @override
  String get nutritionLogFoodDescription => 'Ce que vous avez mangé ou bu';

  @override
  String get nutritionLogFromPhoto => 'Saisir depuis une photo';

  @override
  String get nutritionLogFromPhotoDescription =>
      'Prenez votre assiette en photo';

  @override
  String get platePhotoTitle => 'Saisir depuis une photo';

  @override
  String get platePhotoIntro =>
      'Prenez ou choisissez une photo de votre repas. Threkir estime ce qu\'il y a dans l\'assiette, et vous vérifiez et modifiez chaque entrée avant tout enregistrement.';

  @override
  String get platePhotoTakePhoto => 'Prendre une photo';

  @override
  String get platePhotoChoosePhoto => 'Choisir une photo';

  @override
  String get platePhotoPreviewLabel => 'Votre photo de repas';

  @override
  String get platePhotoNoteLabel => 'Note (facultatif)';

  @override
  String get platePhotoNoteHint => 'p. ex. demi-portion, sans sauce';

  @override
  String get platePhotoEstimate => 'Estimer';

  @override
  String get platePhotoEstimating => 'Estimation…';

  @override
  String get platePhotoEmpty =>
      'Aucun aliment n\'a été reconnu sur cette photo. Revenez en arrière pour en essayer une autre, ou saisissez le repas à la main.';

  @override
  String get platePhotoReviewHeading => 'Vérifiez avant d\'enregistrer';

  @override
  String get platePhotoReviewHint =>
      'Ce sont des estimations. Corrigez ce qui semble faux et retirez ce qui n\'y est pas.';

  @override
  String get platePhotoMealSlot => 'Repas';

  @override
  String get platePhotoItemName => 'Aliment';

  @override
  String platePhotoRemoveItem(String name) {
    return 'Retirer $name';
  }

  @override
  String get platePhotoLowConfidence => 'Estimation incertaine';

  @override
  String get platePhotoCalories => 'kcal';

  @override
  String get platePhotoProtein => 'Protéines (g)';

  @override
  String get platePhotoCarbs => 'Glucides (g)';

  @override
  String get platePhotoFat => 'Lipides (g)';

  @override
  String platePhotoSave(int count) {
    return 'Enregistrer les entrées ($count)';
  }

  @override
  String get platePhotoSaving => 'Enregistrement…';

  @override
  String get platePhotoErrorConsent =>
      'La saisie par photo de repas nécessite l\'information sur l\'IA mise à jour.';

  @override
  String get platePhotoErrorPro =>
      'La saisie depuis une photo est une fonctionnalité Pro.';

  @override
  String get platePhotoErrorRate =>
      'Vous avez saisi beaucoup de photos cette heure-ci. Réessayez plus tard ou saisissez le repas à la main.';

  @override
  String get platePhotoErrorInvalid =>
      'Cette image n\'a pas pu être lue. Essayez une autre photo.';

  @override
  String get platePhotoErrorNotUnderstood =>
      'Impossible de distinguer les aliments sur cette photo. Essayez une autre photo ou saisissez-les à la main.';

  @override
  String get platePhotoErrorUnavailable =>
      'La saisie depuis une photo n\'est pas disponible pour le moment. Saisissez le repas à la main.';

  @override
  String get nutritionCalories => 'Calories';

  @override
  String get nutritionProtein => 'Protéines';

  @override
  String get nutritionCarbs => 'Glucides';

  @override
  String get nutritionFat => 'Lipides';

  @override
  String get nutritionFiber => 'Fibres';

  @override
  String get nutritionSugar => 'Sucre';

  @override
  String get nutritionSodium => 'Sodium';

  @override
  String get nutritionSaturatedFat => 'Graisses saturées';

  @override
  String get nutritionCholesterol => 'Cholestérol';

  @override
  String get nutritionNutrients => 'Nutriments';

  @override
  String get nutritionNutrientsHint =>
      'Valeurs de référence. Chaque total ne compte que les aliments enregistrés qui indiquent ce nutriment.';

  @override
  String get nutritionNutrientAtLeast => 'au moins';

  @override
  String nutritionNutrientPartial(int reported, int total, String nutrient) {
    return '$reported aliments enregistrés sur $total indiquent $nutrient';
  }

  @override
  String nutritionNutrientOver(String n, String unit) {
    return '$n $unit de trop';
  }

  @override
  String nutritionNutrientLeft(String n, String unit) {
    return '$n $unit restants';
  }

  @override
  String get nutritionNutrientReached => 'Objectif atteint';

  @override
  String get nutritionNutrientUntargeted => 'Pas d\'objectif quotidien';

  @override
  String get nutritionWater => 'Eau';

  @override
  String get nutritionWaterAdd => 'Ajouter de l\'eau';

  @override
  String get nutritionWaterRemove => 'Retirer de l\'eau';

  @override
  String get nutritionWaterSaveFailed =>
      'Impossible d\'enregistrer votre eau. Réessayez.';

  @override
  String get nutritionWaterLoadFailed =>
      'Impossible de charger votre eau pour ce jour.';

  @override
  String get nutritionNoTargets =>
      'Renseignez votre taille, votre poids, votre âge et votre genre pour voir les objectifs de calories et de macros.';

  @override
  String get nutritionAddBodyMetrics => 'Ajouter mes données corporelles';

  @override
  String get nutritionTargetsLink => 'Objectifs';

  @override
  String get nutritionTargetsTitle => 'Objectifs de calories et de macros';

  @override
  String get nutritionTargetsSubtitle =>
      'Comment l\'objectif du jour est calculé, et les deux réglages qui le déterminent.';

  @override
  String get nutritionTargetsTotal => 'Objectif du jour';

  @override
  String get nutritionTargetsBmr => 'Métabolisme de repos';

  @override
  String get nutritionTargetsBase => 'Objectif de base';

  @override
  String nutritionTargetsBaseFloored(int n) {
    return 'Maintenu au plancher de $n kcal — l\'objectif quotidien le plus bas que nous recommandons.';
  }

  @override
  String get nutritionTargetsExercise => 'Entraînements du jour';

  @override
  String get nutritionTargetsExerciseHint =>
      'Les courses et séances de muscu enregistrées aujourd\'hui s\'ajoutent par-dessus.';

  @override
  String get nutritionTargetsMacrosHeading => 'Macros';

  @override
  String nutritionTargetsProteinHint(String n) {
    return '$n g par kg de poids corporel';
  }

  @override
  String get nutritionTargetsCarbsHint => 'Ce qui reste — votre carburant';

  @override
  String nutritionTargetsFatHint(int n) {
    return '$n% des calories';
  }

  @override
  String get nutritionTargetsDefaultsHeading => 'Vos valeurs par défaut';

  @override
  String get nutritionTargetsDefaultsHint =>
      'Le niveau d\'activité correspond à votre journée type hors entraînements — les courses et séances de muscu enregistrées sont ajoutées séparément. Les deux sont enregistrés dès que vous les modifiez.';

  @override
  String get nutritionTargetsMetricsHeading => 'Données corporelles';

  @override
  String get nutritionTargetsMetricsHint =>
      'La taille, le poids, la date de naissance et le genre sont des données de santé : leur modification est donc soumise à votre consentement.';

  @override
  String get nutritionTargetsEditMetrics => 'Modifier les données corporelles';

  @override
  String get nutritionTargetsUnset => 'Non renseigné';

  @override
  String get nutritionTargetsUnknown => 'Inconnu';

  @override
  String get nutritionTargetsEmptyTitle => 'Pas encore d\'objectifs';

  @override
  String get nutritionTargetsEmptyBody =>
      'Renseignez votre taille, votre poids, votre date de naissance et votre genre et vos objectifs de calories et de macros apparaîtront ici.';

  @override
  String get nutritionTargetsAge => 'Âge';

  @override
  String nutritionTargetsAgeYears(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n ans',
      one: '$n an',
    );
    return '$_temp0';
  }

  @override
  String get nutritionTargetsAgeConsentWithheld =>
      'Nécessite le consentement aux données de santé';

  @override
  String get nutritionTargetsLoadError =>
      'Impossible de charger vos objectifs.';

  @override
  String get nutritionWeeklyTrend => '7 derniers jours';

  @override
  String nutritionCaloriesLeft(int n) {
    return '$n kcal restantes';
  }

  @override
  String nutritionCaloriesOver(int n) {
    return '$n kcal de trop';
  }

  @override
  String nutritionCaloriesEaten(int n) {
    return '$n kcal consommées';
  }

  @override
  String get nutritionOnTarget => 'Objectif atteint';

  @override
  String nutritionMacroOver(int n) {
    return '$n au-dessus de l\'objectif';
  }

  @override
  String get nutritionMacroReached => 'Objectif atteint';

  @override
  String nutritionWaterAmount(String consumed, String target) {
    return '$consumed / $target L';
  }

  @override
  String get nutritionWaterGoalReached => 'Objectif atteint';

  @override
  String get nutritionWeekOnGoal => 'Objectif atteint';

  @override
  String nutritionWeekUnderGoal(int n) {
    return '$n sous l\'objectif/jour';
  }

  @override
  String nutritionWeekOverGoal(int n) {
    return '$n au-dessus/jour';
  }

  @override
  String nutritionWeekProtein(int met, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total jours',
      one: '$total jour',
    );
    return 'Protéines $met/$_temp0';
  }

  @override
  String get nutritionGoalLine => 'Objectif quotidien';

  @override
  String nutritionGoalBreakdown(int base, int exercise) {
    return 'Objectif $base + $exercise kcal brûlées aujourd\'hui';
  }

  @override
  String get dashGymReadinessIncluded =>
      'Vos séances de muscu récentes sont prises en compte dans votre fatigue.';

  @override
  String get dashGymReadinessExcluded =>
      'La charge de muscu est exclue de votre forme à la course.';

  @override
  String get prefsExcludeGymFromReadiness =>
      'Exclure la charge de muscu de la forme à la course';

  @override
  String get prefsExcludeGymFromReadinessHint =>
      'Par défaut, les séances de muscu augmentent votre fatigue et réduisent votre forme, comme une course. Activez ceci pour que votre forme, votre fatigue et votre fraîcheur ne reposent que sur les courses.';

  @override
  String get prefsHrMedicationAffected =>
      'Ma fréquence cardiaque est modifiée par un médicament';

  @override
  String get prefsHrMedicationAffectedHint =>
      'Par exemple un bêtabloquant. Les zones selon l\'âge et la charge d\'entraînement cardiaque sont sous-estimées : la charge est donc signalée comme moins fiable. C\'est une donnée de santé, effacée si vous retirez votre consentement.';

  @override
  String get prefsHrMedicationNeedsConsent =>
      'C\'est une donnée de santé : il faut d\'abord votre consentement aux données de santé.';

  @override
  String get prefsHrMedicationSetMaxHr =>
      'Indiquez une fréquence cardiaque max mesurée, lors d\'un effort intense ou d\'un test, pour que vos zones vous correspondent.';

  @override
  String get nutritionCalendarOpen => 'Afficher le mois';

  @override
  String get nutritionCalendarClose => 'Afficher la semaine';

  @override
  String get nutritionCalendarKey =>
      'La barre sous un jour indique la part de votre objectif que vous avez consommée.';

  @override
  String nutritionCalendarDayLogged(String date, String n) {
    return '$date, $n kcal';
  }

  @override
  String nutritionCalendarDayEmpty(String date) {
    return '$date, rien d\'enregistré';
  }

  @override
  String get nutritionMacrosToggle => 'Macros';

  @override
  String nutritionAddToMeal(String meal) {
    return '$meal : ajouter un aliment';
  }

  @override
  String nutritionAddUsual(String item, String meal) {
    return '$meal : ajouter $item';
  }

  @override
  String nutritionFoodAdded(String item) {
    return 'Ajouté : $item';
  }

  @override
  String get nutritionRecentHeading => 'Aliments récents';

  @override
  String get nutritionSavedHeading => 'Repas et recettes enregistrés';

  @override
  String get nutritionAddDone => 'Terminé';

  @override
  String nutritionAddedCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n aliments ajoutés',
      one: '$n aliment ajouté',
    );
    return '$_temp0';
  }

  @override
  String get nutritionEditTitle => 'Modifier l\'aliment';

  @override
  String get nutritionEditSave => 'Enregistrer';

  @override
  String get nutritionEditFailed =>
      'Impossible d\'enregistrer la modification. Réessayez.';

  @override
  String get nutritionEditAmount => 'Quantité';

  @override
  String nutritionMealMenu(String meal) {
    return '$meal : plus d\'options';
  }

  @override
  String get nutritionMealSeeDetail => 'Voir les détails';

  @override
  String get nutritionMealSaveAsMeal => 'Enregistrer comme repas';

  @override
  String get nutritionMealSaveAsRecipe => 'Enregistrer comme recette';

  @override
  String get nutritionMoreHeading => 'Nutriments et tendances';

  @override
  String get nutritionSlotBreakfast => 'Petit-déjeuner';

  @override
  String get nutritionSlotLunch => 'Déjeuner';

  @override
  String get nutritionSlotDinner => 'Dîner';

  @override
  String get nutritionSlotSnack => 'En-cas';

  @override
  String get nutritionMealProtein => 'Protéines';

  @override
  String get nutritionMealCarbs => 'Glucides';

  @override
  String get nutritionMealFat => 'Lipides';

  @override
  String get nutritionMealItemsHeading => 'Aliments';

  @override
  String get nutritionMealNoItems => 'Rien d\'enregistré pour ce repas.';

  @override
  String get nutritionMealTrendHeading => '7 derniers jours';

  @override
  String get nutritionDelete => 'Supprimer';

  @override
  String get nutritionEstimate => 'Estimation';

  @override
  String get nutritionEstimateHint =>
      'Les quantités de cet aliment sont une estimation';

  @override
  String nutritionDeleteFailed(String error) {
    return 'Impossible de supprimer l\'entrée : $error';
  }

  @override
  String get nutritionOfflineCached =>
      'Hors ligne — affichage des entrées enregistrées';

  @override
  String get nutritionLogTitle => 'Enregistrer un aliment';

  @override
  String get nutritionSearchHint => 'Rechercher un aliment';

  @override
  String get nutritionSearching => 'Recherche…';

  @override
  String nutritionSearchKcalPer100g(int kcal) {
    return '$kcal kcal / 100 g';
  }

  @override
  String get nutritionNoResults =>
      'Aucun résultat. Essayez un autre terme ou saisissez-le manuellement ci-dessous.';

  @override
  String get nutritionSearchFailed =>
      'Échec de la recherche. Vérifiez votre connexion, puis réessayez ou saisissez-le manuellement ci-dessous.';

  @override
  String get nutritionSearchRetry => 'Réessayer la recherche';

  @override
  String get nutritionSourceOff => 'Open Food Facts';

  @override
  String get nutritionSourceUsda => 'USDA';

  @override
  String get nutritionScanBarcode => 'Scanner le code-barres';

  @override
  String get nutritionScanHint =>
      'Pointez la caméra vers un code-barres produit';

  @override
  String get nutritionScanLookingUp => 'Recherche…';

  @override
  String get nutritionScanNotFound =>
      'Aucun produit trouvé pour ce code-barres. Faites une recherche ou saisissez-le manuellement.';

  @override
  String get nutritionScanFailed =>
      'Échec du scan. Faites une recherche ou saisissez-le manuellement.';

  @override
  String get nutritionScanPermissionDenied =>
      'L\'accès à la caméra est nécessaire pour scanner un code-barres. Vous pouvez toujours faire une recherche ou saisir l\'aliment manuellement.';

  @override
  String get nutritionScanOpenSettings => 'Ouvrir les réglages';

  @override
  String get nutritionSaveFailed =>
      'Impossible d\'enregistrer l\'aliment. Réessayez.';

  @override
  String get nutritionMealSlot => 'Repas';

  @override
  String get nutritionManualEntry => 'Saisir manuellement';

  @override
  String get nutritionItemName => 'Nom de l\'aliment';

  @override
  String get nutritionPortionGrams => 'Portion (g)';

  @override
  String get nutritionAdd => 'Ajouter';

  @override
  String get nutritionCancel => 'Annuler';

  @override
  String get nutritionSaveAsMealTitle => 'Enregistrer comme repas';

  @override
  String get nutritionTemplateName => 'Nom du repas';

  @override
  String get nutritionTemplateNamePlaceholder =>
      'ex. Petit-déjeuner avant la course';

  @override
  String get nutritionSaveTemplate => 'Enregistrer le repas';

  @override
  String get nutritionTemplateSaved => 'Repas enregistré.';

  @override
  String nutritionTemplateSaveFailed(String error) {
    return 'Impossible d\'enregistrer le repas : $error';
  }

  @override
  String nutritionTemplateDeleteFailed(String error) {
    return 'Impossible de supprimer le repas enregistré : $error';
  }

  @override
  String nutritionTemplateItems(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n éléments',
      one: '$n élément',
    );
    return '$_temp0';
  }

  @override
  String get nutritionDeleteTemplate => 'Supprimer';

  @override
  String get nutritionDeleteTemplateTitle => 'Supprimer ce repas enregistré ?';

  @override
  String nutritionDeleteTemplateMessage(String name) {
    return '$name sera supprimé. Les repas déjà enregistrés à partir de celui-ci restent dans votre journal.';
  }

  @override
  String get nutritionSaveAsRecipeTitle => 'Enregistrer comme recette';

  @override
  String get nutritionRecipeName => 'Nom de la recette';

  @override
  String get nutritionRecipeNamePlaceholder => 'ex. Bol poulet et riz';

  @override
  String get nutritionRecipeServings => 'Portions';

  @override
  String get nutritionRecipeServingsHint =>
      'Les ingrédients sont additionnés puis divisés par le nombre de portions. Enregistrer une portion ajoute une seule entrée avec les macros combinés.';

  @override
  String get nutritionSaveRecipe => 'Enregistrer la recette';

  @override
  String get nutritionRecipeSaved => 'Recette enregistrée.';

  @override
  String nutritionRecipeSaveFailed(String error) {
    return 'Impossible d\'enregistrer la recette : $error';
  }

  @override
  String nutritionRecipeDeleteFailed(String error) {
    return 'Impossible de supprimer la recette : $error';
  }

  @override
  String nutritionRecipeMeta(int n, num servings) {
    final intl.NumberFormat servingsNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String servingsString = servingsNumberFormat.format(servings);

    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n ingrédients',
      one: '$n ingrédient',
    );
    String _temp1 = intl.Intl.pluralLogic(
      servings,
      locale: localeName,
      other: '$servingsString portions',
      one: '$servingsString portion',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String get nutritionDeleteRecipe => 'Supprimer';

  @override
  String get nutritionDeleteRecipeTitle => 'Supprimer cette recette ?';

  @override
  String nutritionDeleteRecipeMessage(String name) {
    return '$name sera supprimée. Les repas déjà enregistrés à partir d\'elle restent dans votre journal.';
  }

  @override
  String get sessionEmpty => 'Aucun plan de séance pour le moment.';

  @override
  String get sessionEmptyHint =>
      'Créez sur le web une séquence de yoga, pilates ou cours réutilisable.';

  @override
  String get sessionUntitled => 'Séance sans titre';

  @override
  String get sessionNotFound => 'Plan de séance introuvable.';

  @override
  String get sessionMakePublic => 'Rendre public';

  @override
  String get sessionMakePrivate => 'Rendre privé';

  @override
  String get sessionVisibilityError => 'Impossible de modifier la visibilité.';

  @override
  String sessionStepHold(Object name, Object seconds) {
    return '$name · tenue ${seconds}s';
  }

  @override
  String sessionStepReps(Object name, int reps) {
    return '$name · $reps rép.';
  }

  @override
  String sessionStepFlow(Object name, Object seconds) {
    return '$name · flow ${seconds}s';
  }

  @override
  String sessionSideLeft(Object name) {
    return '$name (gauche)';
  }

  @override
  String sessionSideRight(Object name) {
    return '$name (droite)';
  }

  @override
  String sessionEstDuration(Object minutes) {
    return 'Environ $minutes min';
  }

  @override
  String get gymSessionStart => 'Démarrer la séance';

  @override
  String gymSessionStep(int set, int sets, int position, int total) {
    return 'Série $set sur $sets · $position sur $total dans la séance';
  }

  @override
  String get gymSessionComplete => 'Séance terminée';

  @override
  String get gymSessionSkipSet => 'Passer la série';

  @override
  String get gymSessionRewind => 'Précédent';

  @override
  String get gymSessionAbandon => 'Abandonner';

  @override
  String get gymSessionFinish => 'Terminer';

  @override
  String get gymSessionDiscardTitle => 'Abandonner la séance ?';

  @override
  String get gymSessionDiscardBody =>
      'Votre progression dans cette séance ne sera pas enregistrée.';

  @override
  String get gymSessionDiscardConfirm => 'Abandonner';

  @override
  String get gymSessionLeaveSaveFailed =>
      'Impossible d\'enregistrer votre brouillon — vous êtes toujours ici, rien n\'est perdu. Réessayez ou abandonnez la séance volontairement.';

  @override
  String get gymSessionLeaveTitle => 'Quitter la séance ?';

  @override
  String get gymSessionLeaveBody =>
      'Vos séries enregistrées sont conservées en brouillon — vous pourrez reprendre la séance depuis l\'onglet Muscu, ou la supprimer.';

  @override
  String get gymSessionFinishedElsewhere =>
      'Vous avez terminé cette séance sur un autre appareil. Les séries que vous enregistrez ici y sont ajoutées.';

  @override
  String get gymSessionFinishedElsewhereLeaveBody =>
      'Les séries enregistrées ici sont ajoutées à la séance que vous avez terminée sur un autre appareil.';

  @override
  String get gymSessionLeaveFinished => 'Quitter';

  @override
  String get gymKeptBoth =>
      'Cette séance a aussi été modifiée sur un autre appareil. Nous avons gardé les séries et les notes des deux : vérifiez s\'il y a des doublons, et si le titre et la durée sont corrects.';

  @override
  String get gymBroughtBack =>
      'Cette séance a été supprimée sur un autre appareil. Nous l\'avons gardée parce que vous l\'avez modifiée ici.';

  @override
  String get gymSessionLeaveDraft => 'Quitter — garder le brouillon';

  @override
  String get gymSessionKeepGoing => 'Continuer la séance';

  @override
  String get gymDraftTitle => 'Séance en cours';

  @override
  String gymDraftSetCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count séries enregistrées',
      one: '1 série enregistrée',
    );
    return '$_temp0';
  }

  @override
  String get gymComposeDraftTitle => 'Séance non terminée';

  @override
  String get gymComposeDraftBody =>
      'Vous avez commencé cette séance sans jamais l\'enregistrer.';

  @override
  String get gymDraftResume => 'Reprendre';

  @override
  String get gymDraftSave => 'Enregistrer en l\'état';

  @override
  String get gymSessionSaved => 'Entraînement enregistré';

  @override
  String get gymSessionSaveFailed =>
      'Impossible d\'enregistrer l\'entraînement';

  @override
  String gymSessionSetProgress(int done, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$done séries sur $total terminées',
      one: '$done série sur $total terminée',
    );
    return '$_temp0';
  }

  @override
  String get gymSessionLogSet => 'Terminer la série';

  @override
  String get gymSessionRest => 'Récupération';

  @override
  String gymSessionRestRemaining(Object seconds) {
    return 'Récup. ${seconds}s';
  }

  @override
  String get gymSessionRestSkip => 'Passer la récup.';

  @override
  String get gymSessionTarget => 'Objectif';

  @override
  String gymReviewAdherence(Object pct) {
    return '$pct% de respect';
  }

  @override
  String get gymReviewVerdictCompleted => 'Terminée';

  @override
  String get gymReviewVerdictPartial => 'Partiellement faite';

  @override
  String get gymReviewVerdictAbandoned => 'Abandonnée';

  @override
  String get gymReviewStatusHit => 'Atteint';

  @override
  String get gymReviewStatusPartial => 'Partiel';

  @override
  String get gymReviewStatusMissed => 'Manqué';

  @override
  String get gymReviewStatusExtra => 'Bonus';

  @override
  String get sessionRunStart => 'Démarrer la séance';

  @override
  String sessionRunStep(Object name) {
    return '$name';
  }

  @override
  String get sessionRunDone => 'Terminer le mouvement';

  @override
  String get sessionRunEndRest => 'Terminer le repos';

  @override
  String get sessionRunSkip => 'Passer';

  @override
  String get sessionRunPause => 'Pause';

  @override
  String get sessionRunResume => 'Reprendre';

  @override
  String get sessionRunAbandon => 'Arrêter la séance';

  @override
  String get sessionRunFinish => 'Terminer la séance';

  @override
  String get sessionRunComplete => 'Séance terminée';

  @override
  String get sessionRunSaved => 'Séance enregistrée';

  @override
  String sessionResumePrompt(String plan, int step) {
    return 'Reprendre $plan à l\'étape $step ?';
  }

  @override
  String sessionResumeExpiredPrompt(String plan) {
    return 'Vous avez laissé $plan inachevée il y a plus de 12 heures. Enregistrer ce que vous avez fait comme séance partielle ?';
  }

  @override
  String sessionResumeChangedPrompt(String plan) {
    return '$plan a été modifiée depuis, elle ne peut pas être reprise. Enregistrer ce que vous avez fait comme séance partielle ?';
  }

  @override
  String sessionResumeFinishPrompt(String plan) {
    return 'Vous avez terminé $plan, mais la séance n\'a pas été enregistrée. L\'enregistrer maintenant ?';
  }

  @override
  String get sessionResumeFinishSaving => 'Terminer l\'enregistrement';

  @override
  String get sessionResumeResume => 'Reprendre';

  @override
  String get sessionResumeSavePartial => 'Enregistrer comme partielle';

  @override
  String get sessionResumeDiscard => 'Abandonner';

  @override
  String get sessionResumeDiscarded => 'Séance inachevée abandonnée';

  @override
  String get sessionResumePartialSaved => 'Séance partielle enregistrée';

  @override
  String get sessionRunSaveFailed => 'Impossible d\'enregistrer la séance';

  @override
  String get sessionRunEndTitle => 'Arrêter la séance ?';

  @override
  String sessionRunEndBody(int done, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total mouvements',
      one: '$total mouvement',
    );
    return 'Vous avez fait tout ou partie de $done sur $_temp0. Le chrono est arrêté.';
  }

  @override
  String get sessionRunDiscardTitle => 'Abandonner la séance ?';

  @override
  String get sessionRunDiscardBody =>
      'Votre progression dans cette séance ne sera pas enregistrée.';

  @override
  String get sessionRunDiscardConfirm => 'Abandonner';

  @override
  String get sessionRunVerdictCompleted => 'Terminée';

  @override
  String get sessionRunVerdictPartial => 'Partiellement faite';

  @override
  String get sessionRunVerdictAbandoned => 'Abandonnée';

  @override
  String get sessionRunSwitchSides => 'Changez de côté';

  @override
  String get sessionRunStartStep => 'Démarrer';

  @override
  String get sessionRunGetReady => 'Préparez-vous';

  @override
  String get sessionRunBack => 'Revenir au précédent';

  @override
  String get sessionRunRestart => 'Recommencer ce mouvement';

  @override
  String get sessionRunGo => 'Partez';

  @override
  String get sessionRest => 'Repos';

  @override
  String sessionStepRest(String name, int seconds) {
    return '$name · ${seconds}s';
  }

  @override
  String sessionRunRound(int round, int total) {
    return 'Tour $round sur $total';
  }

  @override
  String sessionRunRepeat(int repeat, int total) {
    return 'Série $repeat sur $total';
  }

  @override
  String sessionRunNext(String step) {
    return 'Ensuite : $step';
  }

  @override
  String get coachingTitle => 'Athlètes et coachs';

  @override
  String get coachingLede =>
      'Encadrez des athlètes en partageant un lien d\'invitation, puis suivez leur entraînement. Ou suivez votre propre coach ici.';

  @override
  String get coachingCancel => 'Annuler';

  @override
  String get coachingMyAthletes => 'Mes athlètes';

  @override
  String get coachingMyAthletesSub => 'Coureurs ayant accepté votre invitation';

  @override
  String get coachingInviteAnAthlete => 'Inviter un athlète';

  @override
  String get coachingCreating => 'Création…';

  @override
  String get coachingPendingInvite => 'Invitation en attente';

  @override
  String coachingPendingInviteSub(String date) {
    return 'Créée le $date · pas encore acceptée';
  }

  @override
  String get coachingCopyLink => 'Copier le lien';

  @override
  String get coachingShareLink => 'Partager le lien';

  @override
  String get coachingRevoke => 'Révoquer';

  @override
  String get coachingNoAthletes =>
      'Aucun athlète pour l\'instant. Invitez-en un pour commencer.';

  @override
  String get coachingRosterTitle => 'Liste des athlètes';

  @override
  String get coachingRosterSubtitle =>
      'Tous vos athlètes en un coup d\'œil — charge, suivi du plan et risque de blessure.';

  @override
  String get coachingRosterLoadFailed =>
      'Impossible de charger la liste de vos athlètes.';

  @override
  String get coachingRosterNeverRun => 'Aucune course';

  @override
  String get coachingRosterNoPlan => 'Aucun plan';

  @override
  String get coachingRosterRiskInsufficient => 'Nouveau';

  @override
  String coachingRosterMissStreak(int n) {
    return '$n manquées d\'affilée';
  }

  @override
  String coachingRosterHrDrift(int pct) {
    return 'FC en footing +$pct %';
  }

  @override
  String get coachingRosterHrDriftHint =>
      'Sur les footings prévus des deux dernières semaines, la fréquence cardiaque est plus haute à allure égale que sur les six semaines d\'avant. Affiché seulement pour les athlètes ayant donné leur consentement aux données de santé.';

  @override
  String get metricEasyHrDriftLabel => 'Dérive cardiaque en endurance';

  @override
  String get metricMissStreakLabel => 'Manquées d\'affilée';

  @override
  String get metricMissStreakDefinition =>
      'Séances prévues d\'affilée, en remontant depuis hier, passées sans course enregistrée. Une séance ignorée ou un jour de repos ne compte pas et n\'interrompt pas la série ; une séance faite y met fin.';

  @override
  String get metricRouteHistoryDefinition =>
      'Une tentative est une course sur cet itinéraire, du même type d\'activité, qui fait plus de 100 m et a un temps enregistré (supérieur à zéro, inférieur à dix jours). Les tentatives sont classées de la plus rapide à la plus lente ; les temps égaux se partagent le même rang, donc une course qui égale le meilleur temps est aussi un record personnel.';

  @override
  String get coachingRosterRiskLow => 'Faible';

  @override
  String get coachingRosterRiskOptimal => 'Optimal';

  @override
  String get coachingRosterRiskElevated => 'Élevé';

  @override
  String get coachingRosterRiskHigh => 'Très élevé';

  @override
  String get coachingRunner => 'Coureur';

  @override
  String coachingCoachingSince(String date) {
    return 'Coaching depuis le $date';
  }

  @override
  String get coachingReview => 'Examiner';

  @override
  String get coachingRemove => 'Retirer';

  @override
  String get coachingMyCoaches => 'Mes coachs';

  @override
  String get coachingMyCoachesSub =>
      'Coachs qui peuvent voir votre entraînement';

  @override
  String get coachingNoCoaches =>
      'Vous n\'avez pas encore accepté d\'invitation de coach.';

  @override
  String get coachingCoach => 'Coach';

  @override
  String coachingLinkedSince(String date) {
    return 'Lié depuis le $date';
  }

  @override
  String get coachingLeave => 'Quitter';

  @override
  String get coachingInviteLinkCopied => 'Lien d\'invitation copié';

  @override
  String get coachingThisAthlete => 'cet athlète';

  @override
  String get coachingThisCoach => 'ce coach';

  @override
  String get coachingRevokeTitle => 'Révoquer l\'invitation ?';

  @override
  String get coachingRevokeBody =>
      'Le lien d\'invitation cessera de fonctionner. Vous pouvez toujours en créer un nouveau.';

  @override
  String get coachingRemoveAthleteTitle => 'Retirer l\'athlète ?';

  @override
  String coachingRemoveAthleteBody(String name) {
    return 'Arrêter le coaching de $name ? Vous perdrez l\'accès à ses courses et plans.';
  }

  @override
  String get coachingLeaveCoachTitle => 'Quitter le coach ?';

  @override
  String coachingLeaveCoachBody(String name) {
    return 'Ne plus partager votre entraînement avec $name ?';
  }

  @override
  String coachingLoadError(String error) {
    return 'Impossible de charger le coaching : $error';
  }

  @override
  String coachingCreateInviteError(String error) {
    return 'Impossible de créer l\'invitation : $error';
  }

  @override
  String coachingRevokeInviteError(String error) {
    return 'Impossible de révoquer l\'invitation : $error';
  }

  @override
  String coachingRemoveAthleteError(String error) {
    return 'Impossible de retirer l\'athlète : $error';
  }

  @override
  String coachingEndLinkError(String error) {
    return 'Impossible de mettre fin au lien : $error';
  }

  @override
  String get coachingAthleteAthleteFallback => 'Athlète';

  @override
  String get coachingAthleteRunnerFallback => 'Coureur';

  @override
  String coachingAthleteCoachingSince(String date) {
    return 'Coaching depuis le $date';
  }

  @override
  String get coachingAthletePlanCompliance => 'Suivi du plan';

  @override
  String get coachingAthleteNoActivePlan => 'Aucun plan d\'entraînement actif.';

  @override
  String get coachingAthleteAssignTitle => 'Attribuer un plan';

  @override
  String coachingAthleteAssignHint(String name) {
    return 'Choisissez l\'un de vos plans à attribuer à $name.';
  }

  @override
  String get coachingAthleteAssignSelectLabel => 'Plan';

  @override
  String get coachingAthleteAssignSelectPlaceholder => 'Choisir un plan…';

  @override
  String get coachingAthleteAssignStartLabel => 'Date de début';

  @override
  String get coachingAthleteAssigning => 'Attribution…';

  @override
  String get coachingAthleteAssignButton => 'Attribuer le plan';

  @override
  String get coachingAthleteAssignNoPlans =>
      'Créez d\'abord un plan d\'entraînement, puis vous pourrez l\'attribuer à vos athlètes.';

  @override
  String get coachingAthleteAssignedByYou => 'Attribué par vous';

  @override
  String coachingAthleteAssignAfterOne(String name, String plan, String end) {
    return 'Le plan « $plan » de $name dure jusqu\'au $end. Un plan attribué ne peut pas le chevaucher : faites-le commencer après cette date.';
  }

  @override
  String coachingAthleteAssignAfterTwo(
    String name,
    String plan,
    String end,
    String next,
    String nextStart,
    String nextEnd,
  ) {
    return 'Le plan « $plan » de $name dure jusqu\'au $end, puis « $next » va du $nextStart au $nextEnd. Un plan attribué ne peut chevaucher ni l\'un ni l\'autre.';
  }

  @override
  String coachingAthleteAssignAfterMany(
    String name,
    int count,
    String plans,
    String end,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count plans à venir',
      one: '$count plan à venir',
    );
    return '$name a encore $_temp0 : $plans. Un plan attribué ne peut chevaucher aucun d\'eux : faites-le commencer après le $end ou dans un intervalle entre eux.';
  }

  @override
  String coachingAthleteAssignOverlapNamed(
    String name,
    String plan,
    String range,
  ) {
    return 'Ces dates chevauchent le plan « $plan » de $name ($range). Choisissez une date de début après sa fin.';
  }

  @override
  String coachingAthleteAssignOverlap(String name) {
    return 'Ces dates chevauchent l\'un des plans actifs de $name. Choisissez une date de début après sa fin.';
  }

  @override
  String get coachingAthleteAssignError =>
      'Impossible d\'attribuer le plan. Veuillez réessayer.';

  @override
  String get coachingAthleteComplete => 'terminé';

  @override
  String coachingAthleteDoneCount(int done, int total) {
    return '$done sur $total faites';
  }

  @override
  String coachingAthleteMissedCount(int n) {
    return 'Manquées : $n';
  }

  @override
  String get coachingAthleteStatusDone => 'Faite';

  @override
  String get coachingAthleteStatusMissed => 'Manquée';

  @override
  String get coachingAthleteStatusUpcoming => 'À venir';

  @override
  String get coachingAthleteStatusSkipped => 'Ignorée';

  @override
  String get coachingAthleteRecentRuns => 'Courses récentes';

  @override
  String get coachingAthleteNoRunsYet =>
      'Aucune course enregistrée pour l\'instant.';

  @override
  String get coachingAthletePrivate => 'Privé';

  @override
  String coachingAthleteAssignSuccess(String name) {
    return 'Plan attribué à $name';
  }

  @override
  String coachingAthleteLoadError(String error) {
    return 'Impossible de charger l\'athlète : $error';
  }

  @override
  String get routeMarkerHeading => 'Repères de parcours';

  @override
  String get routeMarkerAdd => 'Ajouter un repère';

  @override
  String get routeMarkerEmpty =>
      'Aucun repère de parcours. Ajoutez des ravitaillements, des barrières horaires et plus le long du parcours.';

  @override
  String get routeMarkerLoadFailed =>
      'Impossible de charger les repères de ce parcours. Ils n\'ont pas été supprimés — vérifiez votre connexion et réessayez.';

  @override
  String get routeMarkerEdit => 'Modifier le repère';

  @override
  String get routeMarkerDelete => 'Supprimer';

  @override
  String get routeMarkerCancel => 'Annuler';

  @override
  String get routeMarkerSave => 'Enregistrer';

  @override
  String get routeMarkerSaving => 'Enregistrement…';

  @override
  String get routeMarkerKindLabel => 'Type';

  @override
  String get routeMarkerNameLabel => 'Nom';

  @override
  String get routeMarkerNamePlaceholder => 'ex. Ravito 2';

  @override
  String get routeMarkerServicesLabel => 'Services';

  @override
  String get routeMarkerCutoffLabel => 'Barrière horaire';

  @override
  String get routeMarkerCutoffInvalid =>
      'Saisissez la barrière horaire au format HH:MM (24 h)';

  @override
  String get routeMarkerTimeClock => 'Horloge';

  @override
  String get routeMarkerTimeElapsed => 'Écoulé';

  @override
  String get routeMarkerNoteLabel => 'Note';

  @override
  String get routeMarkerTapToPlace => 'Touchez la carte pour placer ce repère.';

  @override
  String get routeMarkerReversedReadOnly =>
      'Les distances partent du départ en sens inverse. Désactivez le sens inverse pour modifier les repères.';

  @override
  String get routeMarkerPendingHint =>
      'Les repères venus du fichier pourront être modifiés une fois l\'itinéraire synchronisé.';

  @override
  String get routeMarkerSnapToggle => 'Aligner sur le tracé de l\'itinéraire';

  @override
  String get routeMarkerPlaced =>
      'Placé. Touchez à nouveau la carte pour le déplacer.';

  @override
  String routeMarkerCutoffAt(String time) {
    return 'Barrière $time';
  }

  @override
  String get routeMarkerLabelRequired => 'Donnez un nom au repère.';

  @override
  String get routeMarkerPlaceRequired =>
      'Placez d\'abord le repère sur la carte.';

  @override
  String get routeMarkerLatLabel => 'Latitude';

  @override
  String get routeMarkerLngLabel => 'Longitude';

  @override
  String get routeMarkerCoordInvalid =>
      'Saisissez une latitude valide (-90 à 90) et une longitude valide (-180 à 180).';

  @override
  String get routeMarkerEnterCoords => 'Saisir l\'emplacement à la place';

  @override
  String routeMarkerSaveFailed(String error) {
    return 'Impossible d\'enregistrer le repère : $error';
  }

  @override
  String routeMarkerDeleteFailed(String error) {
    return 'Impossible de supprimer le repère : $error';
  }

  @override
  String get routeMarkerKindAidStation => 'Ravitaillement';

  @override
  String get routeMarkerKindCutoff => 'Barrière horaire';

  @override
  String get routeMarkerKindCrewAccess => 'Assistance / parking';

  @override
  String get routeMarkerKindHazard => 'Danger';

  @override
  String get routeMarkerKindNote => 'Note';

  @override
  String get routeMarkerKindClimb => 'Montée';

  @override
  String get routeMarkerKindCustom => 'Personnalisé';

  @override
  String get routeMarkerServiceWater => 'Eau';

  @override
  String get routeMarkerServiceFood => 'Nourriture';

  @override
  String get routeMarkerServiceMedical => 'Médical';

  @override
  String get routeMarkerServiceToilets => 'Toilettes';

  @override
  String get routeMarkerServiceDropBag => 'Sac de ravitaillement';

  @override
  String get clubFormEditTitle => 'Modifier le club';

  @override
  String get clubEditorWebsite => 'Site web';

  @override
  String get clubEditorInstagram => 'Instagram';

  @override
  String get clubEditorStrava => 'Strava';

  @override
  String get clubEditorFacebook => 'Facebook';

  @override
  String get clubEditorSaveChanges => 'Enregistrer les modifications';

  @override
  String get clubDetailVisitWebsite => 'Visiter notre site';

  @override
  String get clubDetailEditClub => 'Modifier le club';

  @override
  String get roadbookTitle => 'Roadbook';

  @override
  String get roadbookCrewSheet => 'Roadbook (feuille d\'assistance)';

  @override
  String get roadbookGoalTime => 'Temps visé';

  @override
  String get roadbookStartTime => 'Heure de départ';

  @override
  String get roadbookPlanTitle => 'Plan de course';

  @override
  String get roadbookPlanExplain =>
      'La montre en déduit les heures d\'arrivée et les barrières horaires. Définissez une heure de départ pour envoyer aussi les barrières exprimées en heure de la journée.';

  @override
  String get roadbookPlanCancel => 'Annuler';

  @override
  String get roadbookPlanSend => 'Envoyer';

  @override
  String get roadbookPlanGoalInvalid => 'Saisissez un temps visé comme 4:30:00';

  @override
  String get roadbookEffort => 'Effort';

  @override
  String get roadbookEven => 'Régulier';

  @override
  String get roadbookStart => 'Départ';

  @override
  String get roadbookFinish => 'Arrivée';

  @override
  String get roadbookShare => 'Partager';

  @override
  String get roadbookNoMarkers =>
      'Ajoutez des repères de parcours pour créer un roadbook.';

  @override
  String get roadbookAddElevation => 'Ajouter le dénivelé';

  @override
  String get roadbookElevationUnavailable =>
      'Données d\'altitude indisponibles pour ce parcours';

  @override
  String roadbookSummary(String distance, String vert, String time) {
    return '$distance · $vert D+ · objectif $time';
  }

  @override
  String get roadbookFuel => 'Ravitaillement';

  @override
  String get roadbookHeat => 'Chaleur';

  @override
  String get roadbookCarbs => 'Glucides';

  @override
  String get roadbookFluid => 'Liquide';

  @override
  String roadbookCarbsValue(String grams) {
    return '$grams g';
  }

  @override
  String roadbookFluidValue(String ml) {
    return '$ml ml';
  }

  @override
  String roadbookCarryHint(String gels, String fluid) {
    return 'emporter $gels gels · $fluid ml';
  }

  @override
  String get roadbookWeightToggle => 'Liquides selon le poids';

  @override
  String get roadbookWeightHint =>
      'Ajuste la quantité de liquides à votre poids, dans la fourchette de 400 à 800 ml par heure que la médecine du sport indique pour la course. Une base de planification, pas un test de sudation.';

  @override
  String roadbookWeightUsing(String ml) {
    return 'Liquides : $ml ml par heure d\'après votre poids.';
  }

  @override
  String get roadbookWeightUnavailable =>
      'Pour calculer les liquides selon votre poids, ajoutez votre poids dans Données corporelles et donnez-y votre consentement aux données de santé.';

  @override
  String get roadbookColTarget => 'Objectif';

  @override
  String get roadbookColLegPace => 'Allure du tronçon';

  @override
  String get roadbookTargetAhead => 'en avance';

  @override
  String get roadbookTargetOn => 'dans les temps';

  @override
  String get roadbookTargetBehind => 'en retard';

  @override
  String get checkpointCheckinAction => 'Pointage au checkpoint';

  @override
  String get checkpointCheckinTitle => 'Pointage au ravitaillement';

  @override
  String get checkpointSyncNow => 'Synchroniser maintenant';

  @override
  String get checkpointPending => 'Non synchronisé';

  @override
  String get checkpointLoadFailed => 'Impossible de charger les checkpoints';

  @override
  String get checkpointRetry => 'Réessayer';

  @override
  String get checkpointNone =>
      'Cette course n\'a pas encore de checkpoints. Ajoutez-les sur le web avant que les bénévoles ne pointent les coureurs.';

  @override
  String get checkpointPickLabel => 'CHECKPOINT';

  @override
  String get checkpointBibLabel => 'Numéro de dossard';

  @override
  String get checkpointBibHint => 'Scannez ou saisissez un dossard';

  @override
  String get checkpointBibRequired => 'Saisissez d\'abord un numéro de dossard';

  @override
  String get checkpointStampIn => 'Pointer ENTRÉE';

  @override
  String get checkpointStampOut => 'Pointer SORTIE';

  @override
  String checkpointStampedIn(String bib) {
    return 'Dossard $bib pointé à l\'entrée';
  }

  @override
  String checkpointStampedOut(String bib) {
    return 'Dossard $bib pointé à la sortie';
  }

  @override
  String get checkpointStampFailed => 'Impossible d\'enregistrer ce pointage';

  @override
  String checkpointLoggedHere(int count) {
    return 'ENREGISTRÉS ICI ($count)';
  }

  @override
  String get checkpointNoneLoggedHere =>
      'Aucun coureur enregistré à ce checkpoint pour l\'instant.';

  @override
  String checkpointBibRow(String bib) {
    return 'Dossard $bib';
  }

  @override
  String checkpointInOut(String inTime, String outTime) {
    return 'Entrée $inTime · Sortie $outTime';
  }

  @override
  String get checkpointWeighInTitle => 'Pesée';

  @override
  String get checkpointWeighInConsentBlurb =>
      'Le poids corporel et les notes de mise sous surveillance médicale sont des données de santé, enregistrées uniquement avec le consentement du coureur et visibles uniquement par les officiels de la course.';

  @override
  String get checkpointWeighInConsent =>
      'Le coureur consent à l\'enregistrement de ces données de santé';

  @override
  String get checkpointWeighInBodyWeight => 'Poids corporel';

  @override
  String get checkpointMedicalHold => 'Mettre sous surveillance médicale';

  @override
  String get checkpointWeighInSave => 'Enregistrer et pointer';

  @override
  String get checkpointCancel => 'Annuler';

  @override
  String get challengesTitle => 'Défis';

  @override
  String get challengesSearchHint => 'Rechercher des défis';

  @override
  String get challengesNoMatch => 'Aucun défi ne correspond à votre recherche';

  @override
  String get challengesMyChallenges => 'Mes défis';

  @override
  String get challengesBrowse => 'Explorer';

  @override
  String get challengesEmpty => 'Aucun défi pour l\'instant.';

  @override
  String get challengesBrowseEmpty =>
      'Aucun défi public à rejoindre pour le moment.';

  @override
  String get challengesJoin => 'Rejoindre';

  @override
  String get challengesLeave => 'Quitter';

  @override
  String get challengesDelete => 'Supprimer';

  @override
  String get challengesDeleteChallenge => 'Supprimer le défi';

  @override
  String get challengesMetricDistance => 'Distance';

  @override
  String get challengesMetricDuration => 'Temps';

  @override
  String get challengesMetricVert => 'Dénivelé';

  @override
  String get challengesMetricActivityCount => 'Activités';

  @override
  String get challengesMetricStreak => 'Jours actifs';

  @override
  String challengesGoalProgress(String value, String goal) {
    return '$value sur $goal';
  }

  @override
  String get challengesProgressComplete => 'Terminé';

  @override
  String get challengesPaceAhead => 'En avance sur le rythme';

  @override
  String get challengesPaceOnTrack => 'Dans les temps';

  @override
  String get challengesPaceBehind => 'En retard sur le rythme';

  @override
  String challengesPaceNeedPerDay(String rate) {
    return '$rate par jour pour finir';
  }

  @override
  String challengesEndsIn(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Se termine dans $n jours',
      one: 'Se termine aujourd\'hui',
    );
    return '$_temp0';
  }

  @override
  String get challengesEnded => 'Terminé';

  @override
  String get challengesLeaderboard => 'Classement';

  @override
  String get challengeInviteTitle => 'Invitation à un défi';

  @override
  String get challengeInviteLoadFailed =>
      'Impossible de charger cette invitation. Vérifiez votre connexion et réessayez.';

  @override
  String get challengeInviteMissingTitle =>
      'Ce lien d\'invitation ne fonctionne pas';

  @override
  String get challengeInviteMissingBody =>
      'La personne qui l\'a partagé l\'a peut-être réinitialisé, ou les liens d\'invitation ne sont pas encore disponibles. Demandez-lui un nouveau lien.';

  @override
  String challengeInviteFrom(String name) {
    return 'Invitation de $name';
  }

  @override
  String challengeInviteParticipants(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n participants',
      one: '1 participant',
    );
    return '$_temp0';
  }

  @override
  String challengeInviteStartsIn(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Commence dans $n jours',
      one: 'Commence dans 1 jour',
    );
    return '$_temp0';
  }

  @override
  String get challengeInviteAlreadyIn => 'Vous participez déjà à ce défi.';

  @override
  String get challengeInviteOpen => 'Ouvrir le défi';

  @override
  String get challengeInviteSignInBody =>
      'Connectez-vous ou créez un compte gratuit, et vous rejoindrez le défi aussitôt.';

  @override
  String get challengeInviteJoin => 'Rejoindre le défi';

  @override
  String get challengeInviteLinkTitle => 'Lien d\'invitation';

  @override
  String get challengeInviteLinkBodyPrivate =>
      'Toute personne disposant de ce lien peut voir ce défi et le rejoindre, même s\'il n\'est pas public.';

  @override
  String get challengeInviteLinkBodyPublic =>
      'Toute personne disposant de ce lien peut le rejoindre en un geste après son inscription.';

  @override
  String get challengeInviteLinkLoadFailed =>
      'Impossible de charger le lien d\'invitation.';

  @override
  String get challengeInviteShare => 'Partager le lien';

  @override
  String get challengeInviteCopy => 'Copier le lien';

  @override
  String get challengeInviteCopied => 'Lien copié';

  @override
  String get challengeInviteCopyFailed => 'Impossible de copier le lien.';

  @override
  String get challengeInviteRotate => 'Réinitialiser le lien';

  @override
  String get challengeInviteRotateTitle =>
      'Réinitialiser le lien d\'invitation ?';

  @override
  String get challengeInviteRotateBody =>
      'Le lien actuel cesse de fonctionner immédiatement. Les personnes déjà inscrites restent dans le défi.';

  @override
  String get challengeInviteRotateFailed =>
      'Impossible de réinitialiser le lien. Réessayez.';

  @override
  String get challengeInviteShareBody =>
      'Les défis publics ont aussi une page de partage qui affiche le classement sans connexion.';

  @override
  String get challengeInviteSharePage => 'Partager la page du défi';

  @override
  String get clubInviteLinkTitle => 'Lien d\'invitation';

  @override
  String get clubInviteBodyInvite =>
      'Seules les personnes disposant de ce lien peuvent rejoindre le club.';

  @override
  String get clubInviteBodyRequest =>
      'Toute personne disposant de ce lien rejoint le club immédiatement, sans attendre d\'approbation.';

  @override
  String get clubInviteBodyOpen =>
      'Toute personne disposant de ce lien peut rejoindre le club.';

  @override
  String get clubInviteGenerate => 'Créer un lien d\'invitation';

  @override
  String get clubInviteShare => 'Partager le lien';

  @override
  String get clubInviteCopy => 'Copier le lien';

  @override
  String get clubInviteCopied => 'Lien d\'invitation copié';

  @override
  String get clubInviteCopyFailed => 'Impossible de copier le lien.';

  @override
  String get clubInviteLoadFailed =>
      'Impossible de charger le lien d\'invitation.';

  @override
  String get clubInviteRotate => 'Réinitialiser le lien';

  @override
  String get clubInviteRotateTitle => 'Réinitialiser le lien d\'invitation ?';

  @override
  String get clubInviteRotateBody =>
      'Le lien actuel cesse de fonctionner immédiatement. Les personnes déjà membres restent dans le club.';

  @override
  String get clubInviteRotateFailed =>
      'Impossible de mettre à jour le lien d\'invitation. Réessayez.';

  @override
  String get clubShareClub => 'Partager le club';

  @override
  String get clubShareLinkCopied => 'Lien du club copié';

  @override
  String get challengesLeaderboardEmpty => 'Aucune progression enregistrée.';

  @override
  String challengesLeaderboardRank(int rank) {
    return '#$rank';
  }

  @override
  String get challengesStandingTitle => 'Votre classement';

  @override
  String get challengesStandingTitleTeam => 'Classement de votre équipe';

  @override
  String challengesStandingRank(int rank, int total) {
    return '#$rank sur $total';
  }

  @override
  String challengesStandingTied(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'À égalité avec $n autres',
      one: 'À égalité avec $n autre',
    );
    return '$_temp0';
  }

  @override
  String challengesStandingBehind(String gap, String name) {
    return '$gap derrière $name';
  }

  @override
  String challengesStandingAhead(String gap, String name) {
    return '$gap devant $name';
  }

  @override
  String get challengesStandingLeading => 'En tête';

  @override
  String challengesParticipants(int n) {
    return '$n participants';
  }

  @override
  String get challengesBadgeEarned => 'Badge obtenu';

  @override
  String challengesUnitDays(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n jours',
      one: '$n jour',
    );
    return '$_temp0';
  }

  @override
  String challengesUnitActivities(int n) {
    return '$n';
  }

  @override
  String get challengesMetricParkCourses => 'Parcours de parc';

  @override
  String challengesUnitParkCourses(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n parcours',
      one: '$n parcours',
    );
    return '$_temp0';
  }

  @override
  String get challengesMetricParks => 'Parcs';

  @override
  String challengesUnitParks(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n parcs',
      one: '$n parc',
    );
    return '$_temp0';
  }

  @override
  String get challengesGoalSuffixCourses => 'parcours';

  @override
  String get challengesGoalSuffixParks => 'parcs';

  @override
  String get challengesCollectionLabel => 'Collection de parcs';

  @override
  String get challengesCollectionAny => 'Tous les parcs';

  @override
  String get challengesCollectionsUnread =>
      'Impossible de charger les collections de parcs. Dans un défi créé maintenant, tous les parcs comptent.';

  @override
  String get challengesCollectionRefused =>
      'Cette collection de parcs n\'est plus proposée. Choisissez-en une autre ou « Tous les parcs ».';

  @override
  String get challengesCollectionNamesUnread =>
      'Impossible de charger les collections de parcs : un défi limité à l\'une d\'elles n\'indique donc pas laquelle.';

  @override
  String challengesParksProgress(int n, int m) {
    String _temp0 = intl.Intl.pluralLogic(
      m,
      locale: localeName,
      other: '$m parcs',
      one: '$m parc',
    );
    return '$n sur $_temp0';
  }

  @override
  String challengesParkRegion(String region) {
    return 'Compte les parcours de parc de la région $region';
  }

  @override
  String get challengesLeaveConfirmTitle => 'Quitter le défi ?';

  @override
  String get challengesLeaveConfirm =>
      'Votre progression dans ce défi ne sera plus suivie.';

  @override
  String get challengesDeleteConfirmTitle => 'Supprimer le défi ?';

  @override
  String get challengesDeleteConfirm =>
      'Cela supprime le défi et son classement pour tout le monde. Action irréversible.';

  @override
  String get challengesNotFound => 'Ce défi n\'est pas disponible.';

  @override
  String get challengesJoinFailed => 'Impossible de rejoindre le défi.';

  @override
  String get challengesLeaveFailed => 'Impossible de quitter le défi.';

  @override
  String get challengesDeleteFailed => 'Impossible de supprimer le défi.';

  @override
  String get challengesLoadFailed => 'Impossible de charger les défis.';

  @override
  String get challengesDetailLoadFailed =>
      'Impossible de charger ce défi. Il n\'a pas disparu — vérifiez votre connexion et réessayez.';

  @override
  String get challengesProgressUnavailable =>
      'Progression indisponible – ouvrez pour voir votre résultat';

  @override
  String get challengesTeamNoClub => 'Sans club';

  @override
  String get challengesTeamPrivateClub => 'Club privé';

  @override
  String get fundraiserLoadFailed =>
      'Impossible de charger cette collecte. Vérifiez votre connexion et réessayez.';

  @override
  String get fundraiserTotalsFailed =>
      'Impossible de charger le montant collecté.';

  @override
  String get fundraiserFeedFailed =>
      'Impossible de charger la liste des soutiens.';

  @override
  String fundraiserRaisedOfGoal(String raised, String goal) {
    return '$raised sur $goal collectés';
  }

  @override
  String fundraiserDonorCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count soutiens',
      one: '$count soutien',
    );
    return '$_temp0';
  }

  @override
  String get fundraiserOverGoal => 'Objectif dépassé !';

  @override
  String get fundraiserClosed => 'Cette collecte est clôturée.';

  @override
  String get fundraiserFeedTitle => 'Soutiens récents';

  @override
  String get fundraiserFeedEmpty => 'Soyez le premier à faire un don.';

  @override
  String get fundraiserAnonymous => 'Anonyme';

  @override
  String get fundraiserDonateOnWeb => 'Faire un don sur le web';

  @override
  String get racesTitle => 'Calendrier des épreuves';

  @override
  String get racesSectionUpcoming => 'Épreuves à venir';

  @override
  String get racesSectionAnyTime => 'À courir quand vous voulez';

  @override
  String get racesShowGroup => 'Afficher';

  @override
  String get racesShowAll => 'Tout';

  @override
  String get racesShowRaces => 'Épreuves';

  @override
  String get racesShowCourses => 'Parcours';

  @override
  String get racesAnyTimeParks => 'Parcs';

  @override
  String racesAnyTimeParkLink(String park) {
    return '$park : page du parc';
  }

  @override
  String racesAnyTimeFastest(String year, String time) {
    return 'Meilleur temps $year : $time';
  }

  @override
  String racesAnyTimeFastestBy(String year, String time, String name) {
    return 'Meilleur temps $year : $time par $name';
  }

  @override
  String get racesAnyTimeNoTimeYet =>
      'Aucun temps cette saison pour l\'instant. Le vôtre pourrait être le premier.';

  @override
  String racesAnyTimeAway(String distance) {
    return 'à $distance';
  }

  @override
  String racesAnyTimeNoMatch(String query) {
    return 'Aucun parcours ne correspond à « $query »';
  }

  @override
  String get racesAnyTimeMap => 'Carte';

  @override
  String get racesAnyTimeSeeAll => 'Tout voir';

  @override
  String racesAnyTimeLoadMore(int count) {
    return 'Charger $count de plus';
  }

  @override
  String get racesAnyTimeFastestFailed =>
      'Impossible de charger les meilleurs temps de cette saison.';

  @override
  String get racesSearchPlaceholder => 'Rechercher des épreuves par nom…';

  @override
  String get racesSearchAllPlaceholder =>
      'Rechercher des épreuves, parcs et parcours…';

  @override
  String racesNearChip(String place) {
    return 'Près de $place';
  }

  @override
  String get racesDistanceGroup => 'Distance';

  @override
  String get racesNearPlace => 'Près d\'un lieu';

  @override
  String racesDistanceAway(String distance) {
    return 'à $distance';
  }

  @override
  String get racesDistanceAny => 'Toute distance';

  @override
  String get racesDistance5k => '5 km';

  @override
  String get racesDistance10k => '10 km';

  @override
  String get racesDistanceHalf => 'Semi';

  @override
  String get racesDistanceMarathon => 'Marathon';

  @override
  String get racesDistanceUltra => 'Ultra';

  @override
  String get racesCourseDistanceGroup => 'Longueur du parcours';

  @override
  String get racesCourseDistanceAny => 'Toute longueur';

  @override
  String get racesCourseDistanceUpTo5k => 'Jusqu\'à 5 km';

  @override
  String get racesCourseDistance5kTo10k => '5 à 10 km';

  @override
  String get racesCourseDistance10kToHalf => '10 km au semi';

  @override
  String get racesCourseDistanceOverHalf => 'Plus long qu\'un semi';

  @override
  String get racesCourseSurfaceGroup => 'Revêtement du parcours';

  @override
  String get racesCourseSurfaceAny => 'Tout revêtement';

  @override
  String get racesCourseShapeGroup => 'Forme du parcours';

  @override
  String get racesCourseShapeAny => 'Toute forme';

  @override
  String get racesCourseClosedGroup => 'Parcours fermés';

  @override
  String get racesCourseHideClosed => 'Masquer les parcours fermés';

  @override
  String get racesCourseClosedHint =>
      'Retire les parcours fermés en ce moment. Les parcours saisonniers restent dans la liste.';

  @override
  String get racesAnyTimeNoFilterMatch =>
      'Aucun parcours de parc ne correspond à ces filtres.';

  @override
  String get racesClearFilters => 'Effacer les filtres';

  @override
  String get racesClearCourseFilters => 'Effacer les filtres de parcours';

  @override
  String get racesRacePage => 'Page de l\'épreuve';

  @override
  String get racesTrainForThis => 'S\'entraîner pour cette épreuve';

  @override
  String get racesBuildPlan => 'Créer un plan pour cette épreuve';

  @override
  String get racesTailorWithAi => 'L\'adapter avec l\'IA';

  @override
  String get racesTailorRunsFailed =>
      'Impossible de charger vos courses récentes : « L\'adapter avec l\'IA » ne tient pas compte de votre effort récent.';

  @override
  String racePlanDescribeRace(String name, String date) {
    return 'Épreuve : $name le $date.';
  }

  @override
  String racePlanDescribeDistance(String distance) {
    return 'Distance : $distance.';
  }

  @override
  String racePlanDescribeGoal(String time) {
    return 'Temps visé : $time.';
  }

  @override
  String racePlanDescribeRecent(String distance, String time, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'il y a $days jours',
      one: 'il y a $days jour',
      zero: 'aujourd\'hui',
    );
    return 'Effort récent : $distance en $time, $_temp0.';
  }

  @override
  String racePlanDescribeCourse(String parts) {
    return 'Parcours : $parts.';
  }

  @override
  String racePlanDescribeAscent(String climb) {
    return '$climb de dénivelé positif';
  }

  @override
  String racePlanDescribeDescent(String climb) {
    return '$climb de dénivelé négatif';
  }

  @override
  String racePlanDescribeSurface(String surface) {
    return 'revêtement : $surface';
  }

  @override
  String get racePlanDescribeListSeparator => ', ';

  @override
  String get racesAddToSeason => 'Ajouter à ma saison';

  @override
  String racesAddToSeasonHint(String plan, String date, String days) {
    return 'Commence après la fin de $plan le $date, avec $days jours de récupération.';
  }

  @override
  String get racesWhenGroup => 'Période';

  @override
  String get racesWhenUpcoming => 'À venir';

  @override
  String get racesWhenRecent => 'Résultats récents';

  @override
  String racesWhenHint(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'des $days derniers jours',
      one: 'du $days dernier jour',
    );
    return 'Résultats récents liste les épreuves $_temp0, les plus récentes d\'abord, pour que vous retrouviez une épreuve que vous avez courue et importiez votre résultat.';
  }

  @override
  String racesEmptyRecent(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'des $days derniers jours',
      one: 'du $days dernier jour',
    );
    return 'Aucune épreuve $_temp0 ne correspond à ces filtres.';
  }

  @override
  String get racesDetailLoadFailed =>
      'Impossible de charger cette épreuve. Vérifiez votre connexion et réessayez.';

  @override
  String get racesDetailNotFound =>
      'Cette épreuve n\'est plus dans le calendrier.';

  @override
  String racesSourceProvider(String provider) {
    return 'Publiée sur $provider';
  }

  @override
  String get racesSourceManual => 'Ajoutée par un coureur';

  @override
  String racesSourceClub(String club) {
    return 'Ajoutée par $club';
  }

  @override
  String raceCourseSourceOfficial(String club) {
    return 'Parcours officiel de $club';
  }

  @override
  String raceCourseSourceTraced(String club) {
    return 'Parcours tracé par $club d\'après le plan publié de l\'épreuve';
  }

  @override
  String raceCourseChecked(String date) {
    return 'vérifié le $date';
  }

  @override
  String raceCourseUpdated(String date) {
    return 'Parcours mis à jour le $date';
  }

  @override
  String get raceCourseToolsHeading => 'Parcours de l\'épreuve';

  @override
  String get raceCourseClaim => 'Revendiquer cette épreuve';

  @override
  String get raceCourseClaimTitle =>
      'Revendiquer cette épreuve pour votre club';

  @override
  String get raceCourseClaimBody =>
      'Revendiquer l\'épreuve la marque comme vérifiée et permet à votre club d\'y lier son parcours. Ne revendiquez qu\'une épreuve que votre club organise ou dont il trace les parcours.';

  @override
  String get raceCourseClaimClub => 'Club';

  @override
  String get raceCourseClaimConfirm => 'Revendiquer';

  @override
  String get raceCourseClaimed => 'Épreuve revendiquée.';

  @override
  String get raceCourseClaimFailed =>
      'Impossible de revendiquer cette épreuve.';

  @override
  String get raceCourseLinkCourse => 'Lier un parcours';

  @override
  String get raceCourseChangeCourse => 'Changer de parcours';

  @override
  String get raceCourseLinkTitle => 'Lier le parcours';

  @override
  String get raceCourseLinkRoute => 'Itinéraire du parcours';

  @override
  String get raceCourseLinkNoRoutes =>
      'Votre club n\'a pas encore d\'itinéraire public. Créez-en un depuis l\'onglet Itinéraires du club, rendez-le public, puis liez-le ici.';

  @override
  String get raceCourseRoutesLoadFailed =>
      'Impossible de charger les itinéraires.';

  @override
  String get raceCourseLinkSourceLabel => 'Origine du parcours';

  @override
  String get raceCourseSourceOptionOfficial =>
      'Le parcours officiel de l\'organisateur';

  @override
  String get raceCourseSourceOptionTraced =>
      'Tracé d\'après le plan publié de l\'épreuve';

  @override
  String get raceCourseLinkConfirm => 'Lier le parcours';

  @override
  String get raceCourseLinked => 'Parcours lié.';

  @override
  String get raceCourseLinkFailed => 'Impossible de mettre à jour le parcours.';

  @override
  String get raceCourseMarkChecked => 'Marquer le parcours comme vérifié';

  @override
  String get raceCourseCheckedDone => 'Parcours marqué comme vérifié.';

  @override
  String get raceCourseSuggest => 'Suggérer un parcours';

  @override
  String get raceCourseSuggestTitle =>
      'Suggérer un parcours pour cette épreuve';

  @override
  String get raceCourseSuggestBody =>
      'Choisissez l\'un de vos itinéraires publics. L\'organisateur de l\'épreuve l\'examinera, ou un club vérifié si personne n\'a encore revendiqué l\'épreuve.';

  @override
  String get raceCourseSuggestRoute => 'Votre itinéraire';

  @override
  String get raceCourseSuggestNoRoutes =>
      'Vous n\'avez pas encore d\'itinéraire public. Rendez un itinéraire public pour le suggérer.';

  @override
  String get raceCourseSuggestNote => 'Note (facultatif)';

  @override
  String get raceCourseSuggestConfirm => 'Envoyer la suggestion';

  @override
  String get raceCourseSuggested => 'Suggestion envoyée.';

  @override
  String get raceCourseSuggestFailed =>
      'Impossible d\'envoyer votre suggestion.';

  @override
  String get raceCourseSuggestPending =>
      'Vous avez suggéré un parcours. Il attend d\'être examiné.';

  @override
  String get raceCourseUnlink => 'Retirer le parcours';

  @override
  String get raceCourseUnlinked => 'Parcours retiré.';

  @override
  String get raceCourseOwnSuggestionLoadFailed =>
      'Impossible de vérifier si vous avez déjà suggéré un parcours.';

  @override
  String get raceCourseQueueLoadFailed =>
      'Impossible de charger les suggestions de parcours.';

  @override
  String get raceCourseReviewHeading => 'Suggestions de parcours';

  @override
  String get raceCourseReviewClaimFirst =>
      'Revendiquez cette épreuve pour accepter ou refuser une suggestion.';

  @override
  String get raceCourseReviewApprove => 'Accepter';

  @override
  String get raceCourseReviewReject => 'Refuser';

  @override
  String get raceCourseReviewApproveTitle => 'Accepter ce parcours';

  @override
  String raceCourseReviewApproveBody(String route) {
    return 'Le parcours doit être un itinéraire public de votre club. Choisissez la copie du club de $route.';
  }

  @override
  String get raceCourseReviewApproved => 'Suggestion acceptée et parcours lié.';

  @override
  String get raceCourseReviewRejected => 'Suggestion refusée.';

  @override
  String get raceCourseReviewFailed => 'Impossible d\'examiner la suggestion.';

  @override
  String get racesDetailShare => 'Partager';

  @override
  String racesDetailImportAfterRace(String date) {
    return 'Vous pourrez importer votre résultat officiel à partir du jour J, le $date.';
  }

  @override
  String get racesDetailYourRuns => 'Vos courses à cette épreuve';

  @override
  String get racesCourseHeading => 'Parcours';

  @override
  String racesCourseGain(String value) {
    return '$value de dénivelé positif';
  }

  @override
  String get racesDetailRunsFailed =>
      'Impossible de charger vos courses pour cette épreuve.';

  @override
  String get racesDetailNoRuns =>
      'Aucune course n\'est encore liée à cette épreuve. Après le jour J, importez votre résultat ici ou ouvrez la course que vous avez enregistrée et associez-la à cette épreuve.';

  @override
  String get racesViewResults => 'Voir les résultats';

  @override
  String get racesImportResult => 'Importer mon résultat';

  @override
  String get racesSubmitRace => 'Ajouter une épreuve';

  @override
  String get racesUnverified => 'Non vérifié';

  @override
  String get racesEmpty => 'Aucune épreuve ne correspond encore à ces filtres.';

  @override
  String get racesSearchFailed =>
      'Impossible de charger les épreuves. Vérifiez votre connexion et réessayez.';

  @override
  String racesMatchPrompt(String name) {
    return 'Était-ce le $name ? Importez votre résultat officiel.';
  }

  @override
  String get racesMatchConfirm => 'Importer le résultat';

  @override
  String get racesMatchDismiss => 'Pas cette épreuve';

  @override
  String get racesImported => 'Résultat officiel importé.';

  @override
  String planLinkPromptEarly(String day) {
    return 'Avez-vous fait en avance l\'entraînement prévu $day ?';
  }

  @override
  String planLinkPromptLate(String day) {
    return 'Avez-vous rattrapé l\'entraînement prévu $day ?';
  }

  @override
  String get planLinkConfirm => 'Lier au plan';

  @override
  String get planLinkDismiss => 'Pas celui-ci';

  @override
  String get planLinkLinked => 'Lié à votre plan.';

  @override
  String get planLinkFailed => 'Impossible de lier à votre plan. Réessayez.';

  @override
  String get planLinkDismissFailed =>
      'Impossible d\'enregistrer cette réponse. La question pourra vous être reposée.';

  @override
  String get racesOfficialResult => 'Résultat officiel';

  @override
  String get racesChipTime => 'Temps puce';

  @override
  String get racesGunTime => 'Temps officiel';

  @override
  String get racesOverallPlace => 'Classement général';

  @override
  String get racesAgeGroupPlace => 'Classement par catégorie d\'âge';

  @override
  String get racesDivisionAwardPlace => 'Classement dans la catégorie primée';

  @override
  String get racesAgeGroup => 'Catégorie d\'âge';

  @override
  String get racesBib => 'Dossard';

  @override
  String get racesRunSignUpBibHint =>
      'Saisissez votre dossard pour n\'importer que votre résultat, pas tout le classement.';

  @override
  String get racesPasteResultHint =>
      'Saisissez les détails de votre arrivée depuis la page de résultats de l\'épreuve.';

  @override
  String get racesSave => 'Enregistrer';

  @override
  String get racesCancel => 'Annuler';

  @override
  String get racesEditorTitle => 'Ajouter une épreuve';

  @override
  String get racesFieldName => 'Nom de l\'épreuve';

  @override
  String get racesFieldDate => 'Date';

  @override
  String get racesFieldDistance => 'Distance';

  @override
  String get racesFieldLocation => 'Lieu';

  @override
  String get racesFieldEntryUrl => 'Lien d\'inscription';

  @override
  String get racesFieldResultsUrl => 'Lien des résultats';

  @override
  String get racesSubmitFailed =>
      'Impossible d\'enregistrer l\'épreuve. Veuillez réessayer.';

  @override
  String get racesImportFailed =>
      'Impossible d\'importer le résultat. Veuillez réessayer.';

  @override
  String get navRaces => 'Épreuves';

  @override
  String get integrationsRunsignup => 'RunSignUp';

  @override
  String get integrationsRunsignupConnect =>
      'Importez les résultats d\'épreuves depuis RunSignUp.';

  @override
  String get integrationsRunsignupOpen => 'Ouvrir le calendrier des épreuves';

  @override
  String integrationsInfoAbout(String name) {
    return 'À propos de $name';
  }

  @override
  String get integrationsStravaInfo =>
      'Strava est une appli populaire pour enregistrer et partager ses courses. En la connectant, vos activités Strava sont copiées : les 90 derniers jours d\'abord, puis chaque nouvelle activité dès qu\'elle apparaît. Vous vous connectez à Strava et vous autorisez l\'accès ; vous pouvez vous déconnecter à tout moment.';

  @override
  String get integrationsRunsignupInfo =>
      'RunSignUp gère les inscriptions et les résultats de milliers d\'épreuves sur route. Si vous en avez couru une, retrouvez-la dans le calendrier des épreuves et saisissez votre dossard : votre temps officiel et vos intermédiaires sont rattachés à cette course.';

  @override
  String get integrationsChronotrackInfo =>
      'ChronoTrack chronomètre de nombreuses épreuves sur route avec des puces et des tapis. Si votre épreuve a été chronométrée par ChronoTrack, retrouvez-la dans le calendrier et saisissez votre dossard pour récupérer votre résultat officiel.';

  @override
  String get integrationsRunsignupUnavailable =>
      'L\'import RunSignUp n\'est pas encore disponible. Le collage manuel fonctionne toujours.';

  @override
  String get integrationsChronotrack => 'ChronoTrack';

  @override
  String get integrationsChronotrackConnect =>
      'Importez les résultats des épreuves chronométrées par ChronoTrack.';

  @override
  String get integrationsChronotrackOpen => 'Ouvrir le calendrier des épreuves';

  @override
  String get integrationsChronotrackUnavailable =>
      'L\'import ChronoTrack n\'est pas encore disponible. Le collage manuel fonctionne toujours.';

  @override
  String get routeConditionsTitle => 'Conditions';

  @override
  String get routeConditionsReport => 'Signaler une condition';

  @override
  String get routeConditionsReporting => 'Envoi…';

  @override
  String get routeConditionsReported => 'Condition signalée';

  @override
  String get routeConditionsReportFailed =>
      'Impossible de signaler la condition';

  @override
  String get routeConditionsEmpty => 'Aucun signalement pour l\'instant.';

  @override
  String get routeConditionsLoadFailed =>
      'Impossible de charger les signalements. Vérifiez votre connexion et réessayez.';

  @override
  String get routeConditionsLoading => 'Chargement…';

  @override
  String get routeConditionsCancel => 'Annuler';

  @override
  String get routeConditionsDelete => 'Supprimer';

  @override
  String get routeConditionsDeleteFailed =>
      'Impossible de supprimer le signalement';

  @override
  String get routeConditionsKindLabel => 'Condition';

  @override
  String get routeConditionsSeverityLabel => 'Gravité';

  @override
  String get routeConditionsNoteLabel => 'Note';

  @override
  String get routeConditionsNotePlaceholder =>
      'Que rencontrera le prochain coureur ?';

  @override
  String routeConditionsAtDistance(String distance) {
    return 'à $distance';
  }

  @override
  String get routeConditionMuddy => 'Boueux';

  @override
  String get routeConditionFlooded => 'Inondé';

  @override
  String get routeConditionSnowIce => 'Neige / glace';

  @override
  String get routeConditionOvergrown => 'Envahi par la végétation';

  @override
  String get routeConditionClosed => 'Fermé';

  @override
  String get routeConditionHazard => 'Danger';

  @override
  String get routeConditionClear => 'Dégagé';

  @override
  String get routeConditionOther => 'Autre';

  @override
  String get routeConditionSeverityInfo => 'Info';

  @override
  String get routeConditionSeverityCaution => 'Attention';

  @override
  String get routeConditionSeverityImpassable => 'Impraticable';

  @override
  String get prefTurnByTurnCues => 'Guidage vocal virage par virage';

  @override
  String get prefTurnByTurnCuesSubtitle =>
      'Directions vocales en suivant un itinéraire enregistré';

  @override
  String ttsTurnLeftIn(String distance) {
    return 'Dans $distance, tournez à gauche';
  }

  @override
  String ttsTurnRightIn(String distance) {
    return 'Dans $distance, tournez à droite';
  }

  @override
  String get ttsTurnLeftNow => 'Tournez à gauche';

  @override
  String get ttsTurnRightNow => 'Tournez à droite';

  @override
  String get ttsSlightLeft => 'Serrez à gauche';

  @override
  String get ttsSlightRight => 'Serrez à droite';

  @override
  String get ttsUturn => 'Faites demi-tour';

  @override
  String routeOfflinePackDownloading(String percent) {
    return 'Enregistrement de la carte : $percent';
  }

  @override
  String get routeOfflinePackReady => 'Carte enregistrée hors ligne';

  @override
  String routeOfflinePackPartial(String percent) {
    return 'Carte partiellement enregistrée : $percent';
  }

  @override
  String get routeOfflinePackNone => 'Carte pas encore enregistrée';

  @override
  String get routeOfflinePackTooLarge =>
      'Cet itinéraire est trop long pour enregistrer sa carte. L\'itinéraire lui-même est enregistré.';

  @override
  String get badgesSectionTitle => 'Distinctions';

  @override
  String get badgesSectionSubtitle => 'Les jalons que vous avez atteints';

  @override
  String get badgesEmpty => 'Pas encore de badges — continuez à courir.';

  @override
  String get badgesEmptyOther => 'Aucun badge public pour l\'instant.';

  @override
  String badgesEarnedOn(String date) {
    return 'Obtenu le $date';
  }

  @override
  String badgesFeedEarned(int count, String name, String badge) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$name a obtenu $count badges',
      one: '$name a obtenu le badge $badge',
    );
    return '$_temp0';
  }

  @override
  String get feedBadgesLoadFailed =>
      'Impossible de charger les derniers badges des personnes que vous suivez.';

  @override
  String get badgesARunner => 'Un coureur';

  @override
  String get badgesTierBronze => 'Bronze';

  @override
  String get badgesTierSilver => 'Argent';

  @override
  String get badgesTierGold => 'Or';

  @override
  String get badgesTierPlatinum => 'Platine';

  @override
  String get badgesDistanceSingle5kLabel => 'Premier 5 km';

  @override
  String badgesDistanceSingle5kDesc(String distance) {
    return '$distance parcourus en une seule course';
  }

  @override
  String get badgesDistanceSingleHalfLabel => 'Semi-marathon';

  @override
  String badgesDistanceSingleHalfDesc(String distance) {
    return '$distance parcourus en une seule course';
  }

  @override
  String get badgesDistanceSingleMarathonLabel => 'Marathon';

  @override
  String badgesDistanceSingleMarathonDesc(String distance) {
    return '$distance parcourus en une seule course';
  }

  @override
  String get badgesDistanceSingleUltraLabel => 'Ultra';

  @override
  String badgesDistanceSingleUltraDesc(String distance) {
    return '$distance ou plus parcourus en une seule course';
  }

  @override
  String badgesDistanceLifetime100Label(String distance) {
    return 'Club des $distance';
  }

  @override
  String badgesDistanceLifetime100Desc(String distance) {
    return '$distance enregistrés au total';
  }

  @override
  String badgesDistanceLifetime500Label(String distance) {
    return '$distance';
  }

  @override
  String badgesDistanceLifetime500Desc(String distance) {
    return '$distance enregistrés au total';
  }

  @override
  String badgesDistanceLifetime1000Label(String distance) {
    return 'Club des $distance';
  }

  @override
  String badgesDistanceLifetime1000Desc(String distance) {
    return '$distance enregistrés au total';
  }

  @override
  String badgesDistanceLifetime5000Label(String distance) {
    return '$distance';
  }

  @override
  String badgesDistanceLifetime5000Desc(String distance) {
    return '$distance enregistrés au total';
  }

  @override
  String get badgesStreak7Label => 'Série hebdomadaire';

  @override
  String get badgesStreak7Desc => 'Couru 7 jours d\'affilée';

  @override
  String get badgesStreak30Label => 'Série mensuelle';

  @override
  String get badgesStreak30Desc => 'Couru 30 jours d\'affilée';

  @override
  String get badgesStreak100Label => 'Série de cent';

  @override
  String get badgesStreak100Desc => 'Couru 100 jours d\'affilée';

  @override
  String get badgesStreak365Label => 'Série annuelle';

  @override
  String get badgesStreak365Desc => 'Couru 365 jours d\'affilée';

  @override
  String get badgesPr1Label => 'Premier record';

  @override
  String get badgesPr1Desc => 'Vous avez établi votre premier record personnel';

  @override
  String get badgesPr3Label => 'Triple record';

  @override
  String get badgesPr3Desc => 'Records personnels détenus sur 3 distances';

  @override
  String get badgesPr5Label => 'Collectionneur de records';

  @override
  String get badgesPr5Desc =>
      'Records personnels détenus sur toutes les distances';

  @override
  String get badgesPlan1Label => 'Plan terminé';

  @override
  String get badgesPlan1Desc => 'Vous avez terminé un plan d\'entraînement';

  @override
  String get badgesPlan3Label => 'Triple finisher';

  @override
  String get badgesPlan3Desc => 'Vous avez terminé 3 plans d\'entraînement';

  @override
  String get badgesPlan10Label => 'Vétéran des plans';

  @override
  String get badgesPlan10Desc => 'Vous avez terminé 10 plans d\'entraînement';

  @override
  String get badgesParkCourses1Label => 'Premier parcours de parc';

  @override
  String get badgesParkCourses1Desc => 'Parcours de parc terminé';

  @override
  String get badgesParkCourses5Label => 'Habitué des parcs';

  @override
  String get badgesParkCourses5Desc => '5 parcours de parc différents terminés';

  @override
  String get badgesParkCourses10Label => 'Collectionneur de sentiers';

  @override
  String get badgesParkCourses10Desc =>
      '10 parcours de parc différents terminés';

  @override
  String get badgesParkCourses25Label => 'Explorateur de parcs';

  @override
  String get badgesParkCourses25Desc =>
      '25 parcours de parc différents terminés';

  @override
  String get badgesParkComplete1Label => 'Parc bouclé';

  @override
  String get badgesParkComplete1Desc => 'Tous les parcours d\'un parc terminés';

  @override
  String get badgesParkComplete3Label => 'Trois parcs bouclés';

  @override
  String get badgesParkComplete3Desc => 'Tous les parcours de 3 parcs terminés';

  @override
  String get badgesParkComplete10Label => 'Maître des parcs';

  @override
  String get badgesParkComplete10Desc =>
      'Tous les parcours de 10 parcs terminés';

  @override
  String get badgesParkPassport1Label => 'Passeport des parcs';

  @override
  String get badgesParkPassport1Desc =>
      'Un parcours terminé dans chaque parc d\'un État';

  @override
  String get badgesParkPassport3Label => 'Passeport tamponné';

  @override
  String get badgesParkPassport3Desc =>
      'Passeport des parcs complété dans 3 États';

  @override
  String get badgesParkPassport10Label => 'Collectionneur de passeports';

  @override
  String get badgesParkPassport10Desc =>
      'Passeport des parcs complété dans 10 États';

  @override
  String get badgesParkMonths3Label => 'Mois au parc';

  @override
  String get badgesParkMonths3Desc =>
      'Un parcours de parc terminé pendant 3 mois différents';

  @override
  String get badgesParkMonths6Label => 'Six mois de parcs';

  @override
  String get badgesParkMonths6Desc =>
      'Un parcours de parc terminé pendant 6 mois différents';

  @override
  String get badgesParkMonths12Label => 'Une année de parcs';

  @override
  String get badgesParkMonths12Desc =>
      'Un parcours de parc terminé pendant 12 mois différents';

  @override
  String get badgesParkMonths24Label => 'Deux années de parcs';

  @override
  String get badgesParkMonths24Desc =>
      'Un parcours de parc terminé pendant 24 mois différents';

  @override
  String get badgesParkCollection25Label => 'Collection entamée';

  @override
  String get badgesParkCollection25Desc =>
      'Un parcours de parc couru dans un quart des parcs d\'une collection';

  @override
  String get badgesParkCollection50Label => 'Collection à moitié';

  @override
  String get badgesParkCollection50Desc =>
      'Un parcours de parc couru dans la moitié des parcs d\'une collection';

  @override
  String get badgesParkCollection75Label => 'Collection aux trois quarts';

  @override
  String get badgesParkCollection75Desc =>
      'Un parcours de parc couru dans les trois quarts des parcs d\'une collection';

  @override
  String get badgesParkCollection100Label => 'Collection complète';

  @override
  String get badgesParkCollection100Desc =>
      'Un parcours de parc couru dans chaque parc d\'une collection';

  @override
  String get badgesParkLocal1Label => 'Parc du coin';

  @override
  String get badgesParkLocal1Desc =>
      'Parcours de parc couru près de votre lieu enregistré';

  @override
  String get badgesParkLocal3Label => 'Trois parcs du coin';

  @override
  String get badgesParkLocal3Desc =>
      'Parcours de parc courus dans 3 parcs près de votre lieu enregistré';

  @override
  String get badgesParkLocal5Label => 'Cinq parcs du coin';

  @override
  String get badgesParkLocal5Desc =>
      'Parcours de parc courus dans 5 parcs près de votre lieu enregistré';

  @override
  String get racePredictorTitle => 'Prédicteur de temps en compétition';

  @override
  String racePredictorAnchoredOn(String distance, String time) {
    return 'D\'après votre effort sur $distance en $time';
  }

  @override
  String get racePredictorColDistance => 'Distance';

  @override
  String get racePredictorColTime => 'Temps';

  @override
  String get racePredictorColPace => 'Allure';

  @override
  String get racePredictorColConfidence => 'Fiabilité';

  @override
  String get racePredictorConfidenceHigh => 'Élevée';

  @override
  String get racePredictorConfidenceModerate => 'Moyenne';

  @override
  String get racePredictorConfidenceLow => 'Faible';

  @override
  String get racePredictorConfReasonSimilar =>
      'Basé sur des efforts récents proches de cette distance.';

  @override
  String get racePredictorConfReasonExtrapolated =>
      'Extrapolé sur un grand écart de distance — à prendre comme une estimation.';

  @override
  String get racePredictorConfReasonStale =>
      'Ancré sur un effort vieux de quelques semaines.';

  @override
  String get racePredictorConfReasonLimited =>
      'Basé sur des données récentes limitées.';

  @override
  String get racePredictorFootnote =>
      'Équivalence de Riegel à partir de votre meilleur effort récent, pondérée par la récence. Les distances proches sont plus fiables.';

  @override
  String get lineCalibrationEntryTitle => 'Calibrage de ligne';

  @override
  String get lineCalibrationEntrySubtitle =>
      'Version de débogage : chiffres d\'erreur de la ligne de chronométrage';

  @override
  String get lineCalibrationTitle => 'Calibrage de ligne (débogage)';

  @override
  String get lineCalibrationIntro =>
      'Lancez une capture, enregistrez une course qui franchit la ligne, puis arrêtez la capture ici. Chronométrez chaque passage réel sur vidéo avec une horloge synchronisée par NTP et saisissez ces instants. Le CSV ne contient que des chiffres d\'erreur et des comptes.';

  @override
  String lineCalibrationCapturing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Capture en cours : $count positions',
      one: 'Capture en cours : $count position',
    );
    return '$_temp0';
  }

  @override
  String lineCalibrationIdle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'À l\'arrêt : $count positions conservées',
      one: 'À l\'arrêt : $count position conservée',
    );
    return '$_temp0';
  }

  @override
  String get lineCalibrationStart => 'Lancer la capture';

  @override
  String get lineCalibrationStop => 'Arrêter la capture';

  @override
  String get lineCalibrationRefresh => 'Actualiser';

  @override
  String get lineCalibrationLatLabel => 'Latitude du centre de la ligne';

  @override
  String get lineCalibrationLngLabel => 'Longitude du centre de la ligne';

  @override
  String get lineCalibrationBearingLabel => 'Cap de déplacement (degrés)';

  @override
  String get lineCalibrationHalfWidthLabel => 'Demi-largeur (m)';

  @override
  String get lineCalibrationHere => 'Centrer sur ma position';

  @override
  String lineCalibrationMeasure(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Mesurer l\'horloge du serveur ($count allers-retours)',
      one: 'Mesurer l\'horloge du serveur ($count aller-retour)',
    );
    return '$_temp0';
  }

  @override
  String get lineCalibrationOffsetLabel => 'Décalage d\'horloge (ms)';

  @override
  String get lineCalibrationOffsetHelper => 'Serveur moins appareil';

  @override
  String get lineCalibrationApproachLabel => 'Approche';

  @override
  String get lineCalibrationApproach90 => 'À 90° de la ligne';

  @override
  String get lineCalibrationApproach30 => 'À 30° de la ligne';

  @override
  String get lineCalibrationApproachParallel20 => 'Parallèle, à 20 m';

  @override
  String get lineCalibrationApproachParallel40 => 'Parallèle, à 40 m';

  @override
  String get lineCalibrationApproachStanding => 'Immobile sur la ligne';

  @override
  String get lineCalibrationPaceLabel => 'Allure';

  @override
  String get lineCalibrationPaceWalk => 'Marche';

  @override
  String get lineCalibrationPaceRun => 'Course';

  @override
  String get lineCalibrationPaceStill => 'Immobile';

  @override
  String get lineCalibrationCarryLabel => 'Port du téléphone';

  @override
  String get lineCalibrationCarryHand => 'Téléphone en main';

  @override
  String get lineCalibrationCarryPocket => 'Téléphone en poche';

  @override
  String get lineCalibrationInstantsLabel => 'Instants réels de passage';

  @override
  String lineCalibrationInstantsHint(String time, String instant) {
    return '$time ou $instant';
  }

  @override
  String get lineCalibrationInstantsHelper =>
      'Un par ligne. Une heure est lue dans le fuseau horaire de ce téléphone, le jour de la capture ; indiquez un instant ISO avec son fuseau si la capture passe minuit ou si l\'horloge de référence affiche l\'heure UTC.';

  @override
  String get lineCalibrationClockFailed =>
      'Impossible de joindre l\'horloge du serveur ; saisissez le décalage à la main.';

  @override
  String get lineCalibrationNoFix => 'Aucune position.';

  @override
  String get lineCalibrationLineMissing =>
      'Saisissez la ligne : centre, cap de déplacement, demi-largeur.';

  @override
  String get lineCalibrationOffsetMissing =>
      'Mesurez ou saisissez le décalage d\'horloge.';

  @override
  String lineCalibrationInstantsInvalid(String time) {
    return 'Un instant par ligne : $time ou ISO-8601.';
  }

  @override
  String get lineCalibrationFewFixes =>
      'La capture contient moins de deux positions.';

  @override
  String get lineCalibrationLineUnusable =>
      'Cette ligne n\'est pas utilisable.';

  @override
  String get lineCalibrationScore => 'Évaluer cette capture';

  @override
  String lineCalibrationResult(
    int matched,
    int total,
    int missed,
    int falseCount,
    int near,
    String median,
    String p50,
    String p95,
    String offset,
  ) {
    return '$matched sur $total détectés, $missed manqués, $falseCount faux, $near de justesse ; médiane $median ms, |err| p50 $p50 ms, p95 $p95 ms ; décalage ±$offset ms';
  }

  @override
  String lineCalibrationNothingMatched(int ms) {
    return 'Aucune correspondance, mais les détections se situent à $ms ms en médiane des instants réels : vérifiez l\'horloge, le décalage et le fuseau horaire.';
  }

  @override
  String get lineCalibrationShare => 'Partager le CSV';

  @override
  String get lineCalibrationCopy => 'Copier le CSV';

  @override
  String get settingsSectionDeveloper => 'Développeur';

  @override
  String get settingsTabSimWatchSubtitle =>
      'État en direct de la montre personnalisée simulée';

  @override
  String get simWatchTitle => 'Liaison montre simulée';

  @override
  String get simWatchHostLabel => 'Hôte';

  @override
  String get simWatchPortLabel => 'Port';

  @override
  String get simWatchConnect => 'Se connecter';

  @override
  String get simWatchConnecting => 'Connexion…';

  @override
  String get simWatchDisconnect => 'Se déconnecter';

  @override
  String simWatchConnectionFailed(String error) {
    return 'Échec de la connexion : $error';
  }

  @override
  String get simWatchSyncAction => 'Synchroniser les courses de la montre';

  @override
  String simWatchSyncing(int done, int total) {
    return 'Synchronisation… $done/$total';
  }

  @override
  String simWatchResult(int synced, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total courses synchronisées',
      one: '$total course synchronisée',
    );
    return '$synced sur $_temp0 depuis la montre';
  }

  @override
  String simWatchSyncFailed(String error) {
    return 'Échec de la synchronisation de la montre : $error';
  }

  @override
  String get simWatchPushSettingsAction => 'Envoyer les réglages à la montre';

  @override
  String get simWatchSettingsPushed => 'Réglages envoyés à la montre';

  @override
  String simWatchPushSettingsFailed(String error) {
    return 'Échec de l\'envoi des réglages : $error';
  }

  @override
  String get simWatchPushWorkoutAction => 'Envoyer la séance à la montre';

  @override
  String simWatchWorkoutPushed(int steps) {
    String _temp0 = intl.Intl.pluralLogic(
      steps,
      locale: localeName,
      other: '$steps étapes',
      one: '$steps étape',
    );
    return 'Séance envoyée à la montre ($_temp0)';
  }

  @override
  String simWatchPushWorkoutFailed(String error) {
    return 'Échec de l\'envoi de la séance : $error';
  }

  @override
  String get simWatchPushRoadbookAction => 'Envoyer le roadbook à la montre';

  @override
  String simWatchRoadbookPushed(int checkpoints, int cutoffs) {
    String _temp0 = intl.Intl.pluralLogic(
      checkpoints,
      locale: localeName,
      other: '$checkpoints points de contrôle',
      one: '$checkpoints point de contrôle',
    );
    String _temp1 = intl.Intl.pluralLogic(
      cutoffs,
      locale: localeName,
      other: '$cutoffs barrières horaires',
      one: '$cutoffs barrière horaire',
    );
    return 'Roadbook envoyé à la montre ($_temp0, $_temp1)';
  }

  @override
  String simWatchPushRoadbookFailed(String error) {
    return 'Échec de l\'envoi du roadbook : $error';
  }

  @override
  String get simWatchPushCourseAction => 'Envoyer le parcours à la montre';

  @override
  String simWatchCoursePushed(int points) {
    String _temp0 = intl.Intl.pluralLogic(
      points,
      locale: localeName,
      other: '$points points',
      one: '$points point',
    );
    return 'Parcours envoyé à la montre ($_temp0)';
  }

  @override
  String simWatchPushCourseFailed(String error) {
    return 'Échec de l\'envoi du parcours : $error';
  }

  @override
  String get simWatchNoRuns => 'Aucune course à synchroniser sur la montre';

  @override
  String get simWatchWaitingFrames => 'Connecté — en attente de trames…';

  @override
  String get simWatchUptime => 'Temps de fonctionnement';

  @override
  String get simWatchNoFix => 'Pas encore de position GPS';

  @override
  String get simWatchPosition => 'Position';

  @override
  String get simWatchSpeed => 'Vitesse';

  @override
  String get simWatchSatellites => 'Satellites';

  @override
  String get simWatchAltitude => 'Altitude';

  @override
  String get simWatchBaroAltitude => 'Altitude barométrique';

  @override
  String get simWatchAscent => 'Montée';

  @override
  String get simWatchDescent => 'Descente';

  @override
  String get simWatchFixAge => 'Âge de la position';

  @override
  String simWatchSeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String get sessionLoadError => 'Impossible de charger les séances.';

  @override
  String get sessionDetailLoadError =>
      'Impossible de charger ce plan de séance.';

  @override
  String get gymEditorRemoveExerciseTitle => 'Supprimer l\'exercice ?';

  @override
  String get gymEditorRemoveExerciseBody =>
      'Cet exercice et toutes ses séries seront supprimés de cette séance.';

  @override
  String get gymEditorRemoveExerciseConfirm => 'Supprimer';

  @override
  String get eventSubmitRunsLoadError =>
      'Impossible de charger vos courses récentes.';

  @override
  String get racesCouldNotOpenLink => 'Impossible d\'ouvrir ce lien.';

  @override
  String get prefsHrZonesClearTitle =>
      'Effacer les zones de fréquence cardiaque ?';

  @override
  String get prefsHrZonesClearBody =>
      'Vos cinq zones personnalisées seront effacées.';

  @override
  String get prefsHrZonesClearConfirm => 'Effacer';

  @override
  String get signInRequiredMessage =>
      'Connectez-vous pour utiliser cette fonctionnalité.';

  @override
  String get signInRequiredAction => 'Se connecter';

  @override
  String get backendUnavailableMessage =>
      'Impossible de joindre le serveur pour le moment. Les fonctionnalités en ligne sont indisponibles.';

  @override
  String get feedSignedOutMessage =>
      'Connectez-vous pour voir les courses des personnes que vous suivez.';

  @override
  String ttsPaceAlertSpeedUpByKm(int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return 'Accélérez de $_temp0 par kilomètre';
  }

  @override
  String ttsPaceAlertSpeedUpByMi(int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return 'Accélérez de $_temp0 par mile';
  }

  @override
  String ttsPaceAlertSlowDownByKm(int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return 'Ralentissez de $_temp0 par kilomètre';
  }

  @override
  String ttsPaceAlertSlowDownByMi(int sec) {
    String _temp0 = intl.Intl.pluralLogic(
      sec,
      locale: localeName,
      other: '$sec secondes',
      one: '$sec seconde',
    );
    return 'Ralentissez de $_temp0 par mile';
  }

  @override
  String ttsCutoffCatchUp(String distance, String pace) {
    return 'Prochaine barrière horaire dans $distance. Il vous faut $pace pour y arriver.';
  }

  @override
  String get ttsCutoffUnreachable =>
      'Prochaine barrière horaire : le délai est dépassé.';

  @override
  String ttsMarkerAheadOfPlan(String label, String time) {
    return '$label : $time d\'avance sur le plan';
  }

  @override
  String ttsMarkerBehindPlan(String label, String time) {
    return '$label : $time de retard sur le plan';
  }

  @override
  String ttsMarkerOnPlan(String label) {
    return '$label : dans les temps';
  }

  @override
  String ttsPhaseStart(int index, int total, String phrase) {
    return 'Phase $index sur $total. $phrase';
  }

  @override
  String get ttsPhaseHoldBack => 'Retenez-vous. Restez maîtrisé.';

  @override
  String get ttsPhaseSettle => 'Installez-vous sur votre allure cible.';

  @override
  String get ttsPhaseRace =>
      'C\'est le moment de courir. Donnez ce qu\'il vous reste.';

  @override
  String get ttsPhaseEven => 'Gardez un effort régulier.';

  @override
  String ttsPhaseTargetPace(String pace) {
    return 'Objectif : $pace.';
  }

  @override
  String get prefsVoiceCueTypesLabel => 'Annonces vocales';

  @override
  String get prefsCueSplits => 'Intermédiaires';

  @override
  String get prefsCueSplitsSubtitle =>
      'Votre allure (ou vitesse) à chaque passage d\'un repère de split';

  @override
  String get prefsCueSplitsInfo =>
      'Annonce un bref résumé chaque fois que vous terminez un split (réglez la distance sous Intervalle de split). Utilisez Annonce des splits pour choisir l\'allure du split, l\'allure moyenne ou les deux. Exemple : « 1 kilomètre. Allure, 5 minutes 30 secondes au kilomètre. »';

  @override
  String get prefsCueStartFinish => 'Départ et arrivée';

  @override
  String get prefsCueStartFinishSubtitle =>
      '« Course démarrée » au départ, et un résumé à l\'arrivée';

  @override
  String get prefsCueStartFinishInfo =>
      'Confirme le départ de la course et lit votre distance et votre temps à l\'arrêt. Exemple : « Course terminée. 10,0 kilomètres en 52 minutes. »';

  @override
  String get prefsCueOffRoute => 'Hors itinéraire';

  @override
  String get prefsCueOffRouteSubtitle =>
      'Un avertissement quand vous vous écartez de l\'itinéraire suivi';

  @override
  String get prefsCueOffRouteInfo =>
      'Fonctionne seulement si vous démarrez une course avec un itinéraire enregistré. Vous avertit dès que vous vous en écartez pour vous remettre sur la bonne voie. Exemple : « Hors itinéraire. »';

  @override
  String get prefsCuePaceAlerts => 'Alertes d\'écart d\'allure';

  @override
  String get prefsCuePaceAlertsSubtitle =>
      '« Accélérez » / « ralentissez » quand vous vous écartez de votre allure cible';

  @override
  String get prefsCuePaceAlertsInfo =>
      'Nécessite une allure cible. Quand vous vous en écartez de plus de 30 secondes environ, ceci vous indique dans quel sens ajuster et de combien. Exemple : « Accélérez de 8 secondes. »';

  @override
  String get prefsCueWorkoutSteps => 'Étapes de séance';

  @override
  String get prefsCueWorkoutStepsSubtitle =>
      'Annonce chaque étape d\'une séance structurée à son début';

  @override
  String get prefsCueWorkoutStepsInfo =>
      'Actif seulement pendant une séance structurée (une séance de plan ou une séance d\'intervalles). Annonce chaque étape et son objectif pour que vous gardiez les yeux devant. Exemple : « Répétition 3 sur 5. 400 mètres à 4 minutes 30 secondes au kilomètre. »';

  @override
  String get prefsCueCutoffCatchUp => 'Rattrapage de barrière';

  @override
  String get prefsCueCutoffCatchUpSubtitle =>
      'L\'allure nécessaire pour une barrière horaire menacée';

  @override
  String get prefsCueCutoffCatchUpInfo =>
      'Actif seulement sur un itinéraire avec des barrières horaires. Si l\'une est menacée, il lit la distance qui vous en sépare et l\'allure qui permet encore de la tenir. Exemple : « 2 kilomètres jusqu\'à la barrière. 6 minutes au kilomètre. »';

  @override
  String get prefsCueMarkerTargets => 'Repères du parcours';

  @override
  String get prefsCueMarkerTargetsSubtitle =>
      'Si vous êtes en avance ou en retard sur le plan à chaque repère';

  @override
  String get prefsCueMarkerTargetsInfo =>
      'Actif seulement sur un itinéraire dont les repères portent des temps cibles. À chaque passage, il vous dit si vous êtes en avance ou en retard, et de combien. Exemple : « Ravitaillement 2 : 45 secondes d\'avance sur le plan. »';

  @override
  String get prefsCuePhaseTransitions => 'Phases de la stratégie';

  @override
  String get prefsCuePhaseTransitionsSubtitle =>
      'Un repère au début de chaque phase de votre stratégie d\'allure';

  @override
  String get prefsCuePhaseTransitionsInfo =>
      'Actif seulement quand vous choisissez une stratégie d\'allure. Annonce chaque phase et son intention à son début. Exemple : « Phase 2 sur 3. Installez-vous sur votre allure cible. »';

  @override
  String get prefsCueGuidedRun => 'Courses guidées';

  @override
  String get prefsCueGuidedRunSubtitle =>
      'Le script du coach d\'une course guidée choisie avant le départ';

  @override
  String get prefsCueGuidedRunInfo =>
      'Actif seulement quand vous choisissez une course guidée sur l\'écran d\'enregistrement avant de partir. Annonce chaque consigne du script quand vous atteignez son repère. Exemple : « Cinq minutes. Installez-vous sur une allure que vous tiendriez toute la journée. »';

  @override
  String get runGuidedRun => 'Course guidée';

  @override
  String get runGuidedRunNone => 'Aucune course guidée';

  @override
  String get runClearGuidedRunTooltip => 'Retirer la course guidée';

  @override
  String runGuidedRunOption(int minutes, String subtitle) {
    return '$minutes min · $subtitle';
  }

  @override
  String get runRaceStrategy => 'Stratégie d\'allure';

  @override
  String get runStrategyNone => 'Aucune stratégie';

  @override
  String get runClearRaceStrategyTooltip => 'Retirer la stratégie d\'allure';

  @override
  String get runStrategyTenTenTen => '10-10-10';

  @override
  String get runStrategyNegativeSplit => 'Negative split';

  @override
  String get runStrategyEven => 'Allure régulière';

  @override
  String get runStrategyTenTenTenHint => 'Se retenir, se caler, finir fort';

  @override
  String get runStrategyNegativeSplitHint =>
      'Première moitié contrôlée, seconde plus rapide';

  @override
  String get runStrategyEvenHint =>
      'Une allure constante du départ à l\'arrivée';

  @override
  String get runStrategyGoalTime => 'Temps visé';

  @override
  String get runStrategyDistance => 'Distance';

  @override
  String get runStrategyNeedsDistance =>
      'Choisissez un itinéraire ou saisissez une distance pour activer les phases';

  @override
  String get runStrategyInvalidGoal =>
      'Saisissez le temps cible au format h:mm:ss';

  @override
  String runPhaseChip(int index, int total, String intent) {
    return 'Phase $index/$total — $intent';
  }

  @override
  String get phaseIntentHoldBack => 'Retenue';

  @override
  String get phaseIntentSettle => 'Calage';

  @override
  String get phaseIntentRace => 'Compétition';

  @override
  String get phaseIntentEven => 'Régulier';

  @override
  String routeMarkerTargetChip(String time) {
    return 'Objectif $time';
  }

  @override
  String get routeMarkerTargetLabel => 'Temps visé';

  @override
  String get routeMarkerTargetHelper => 'Heures : minutes : secondes';

  @override
  String get routeMarkerTargetInvalid =>
      'Saisissez le temps visé au format h:mm:ss';

  @override
  String get routeMarkerOfficialBadge => 'Propriétaire du parcours';

  @override
  String get routeMarkerDistanceAlongLabel => 'Distance le long du parcours';

  @override
  String get routeMarkerDistanceInvalid =>
      'Saisissez une distance valide le long du parcours.';

  @override
  String get watchScreensTitle => 'Écrans de la montre';

  @override
  String get watchScreensAction => 'Composer les écrans de la montre';

  @override
  String watchScreensCount(int count, int max) {
    return '$count écran(s) sur $max';
  }

  @override
  String get watchScreensEmptyTitle => 'Aucun écran composé';

  @override
  String get watchScreensEmptyBody =>
      'La montre parcourt ses pages intégrées tant que vous n\'en composez aucun. Ajoutez un écran pour choisir ce qu\'il affiche.';

  @override
  String get watchScreensAdd => 'Ajouter un écran';

  @override
  String watchScreensFull(int max) {
    return 'Une montre accepte au plus $max écrans.';
  }

  @override
  String watchScreensHeading(int index) {
    return 'Écran $index';
  }

  @override
  String get watchScreensLayout => 'Disposition';

  @override
  String watchScreensSlot(int index) {
    return 'Emplacement $index';
  }

  @override
  String get watchScreensMoveUp => 'Monter';

  @override
  String get watchScreensMoveDown => 'Descendre';

  @override
  String get watchScreensRemove => 'Supprimer l\'écran';

  @override
  String watchScreensRemoveTitle(int index) {
    return 'Supprimer l\'écran $index ?';
  }

  @override
  String watchScreensRemoveBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count mesures disparaîtront',
      one: '$count mesure disparaîtra',
    );
    return '$_temp0 avec lui.';
  }

  @override
  String get watchScreensRemoveConfirm => 'Supprimer';

  @override
  String get watchScreensCancel => 'Annuler';

  @override
  String watchScreensShrinkTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count mesures',
      one: '$count mesure',
    );
    return 'Abandonner $_temp0 ?';
  }

  @override
  String watchScreensShrinkBody(String layout, int slots, String dropped) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other: '$slots emplacements',
      one: '$slots emplacement',
    );
    return 'Une disposition $layout affiche $_temp0, donc $dropped ne serait plus affiché.';
  }

  @override
  String get watchScreensShrinkConfirm => 'Changer de disposition';

  @override
  String get watchScreensPushAction => 'Envoyer les écrans à la montre';

  @override
  String watchScreensPushed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count écrans envoyés',
      one: '$count écran envoyé',
    );
    return '$_temp0 à la montre';
  }

  @override
  String get watchScreensCleared => 'Écrans composés effacés sur la montre';

  @override
  String watchScreensPushFailed(String error) {
    return 'Échec de l\'envoi des écrans : $error';
  }

  @override
  String get watchScreensLoadFailed =>
      'Impossible de lire les écrans enregistrés.';

  @override
  String get watchScreensStartOver => 'Recommencer';

  @override
  String get watchLayoutSingle => 'Simple';

  @override
  String get watchLayoutDuo => 'Duo';

  @override
  String get watchLayoutTrio => 'Trio';

  @override
  String get watchMetricElapsed => 'Temps écoulé';

  @override
  String get watchMetricDistance => 'Distance';

  @override
  String get watchMetricAvgPace => 'Allure moyenne';

  @override
  String get watchMetricLapElapsed => 'Temps du tour';

  @override
  String get watchMetricHeartRate => 'Fréquence cardiaque';

  @override
  String get watchMetricPacerDelta => 'Écart au meneur d\'allure';

  @override
  String get watchMetricGuidedRunRemaining => 'Consigne de course guidée';

  @override
  String get watchMetricWorkoutRemaining => 'Étape de séance';

  @override
  String get watchMetricRacePrediction => 'Temps prévu en compétition';

  @override
  String get watchMetricCutoffMargin => 'Marge avant barrière';

  @override
  String get watchMetricTrainingStress => 'Charge d\'entraînement';

  @override
  String get watchMetricRoadbookNext => 'Prochain ravitaillement';

  @override
  String get watchMetricFuelCarbs => 'Glucides';

  @override
  String get watchMetricGearWear => 'Usure de l\'équipement';

  @override
  String get watchMetricEasyPace => 'Allure facile';

  @override
  String get watchMetricVo2Max => 'VO2 max';

  @override
  String get watchMetricAltitude => 'Altitude';

  @override
  String get watchMetricDistanceToStart => 'Distance jusqu\'au départ';

  @override
  String get watchMetricDaylightCountdown => 'Lumière du jour restante';

  @override
  String get watchMetricWaypointDistance => 'Distance au point de repère';

  @override
  String get watchMetricClimbGain => 'Dénivelé positif';

  @override
  String get watchMetricRecapDistance => 'Distance de l\'année';

  @override
  String get watchMetricCurrentStreak => 'Série en cours';

  @override
  String get watchMetricSyncedMovingTime => 'Temps en mouvement';

  @override
  String get watchMetricPrAge => 'Ancienneté du record';

  @override
  String get watchMetricPlanReplanChanges => 'Modifications du replanning';

  @override
  String get watchMetricPlanAdaptiveChanges => 'Modifications adaptatives';

  @override
  String get watchMetricReadinessScore => 'État de forme';

  @override
  String get watchMetricGoalPercent => 'Progression de l\'objectif';

  @override
  String get watchMetricTurnCueDistance => 'Prochain virage';

  @override
  String get watchMetricRouteSimplifyDistance => 'Distance du parcours';

  @override
  String get watchMetricAutoEffortMatched => 'Segments détectés';

  @override
  String get watchMetricRouteElevTotal => 'Dénivelé du parcours';

  @override
  String get watchMetricRaceDayDays => 'Jours avant l\'épreuve';

  @override
  String get watchMetricSleepBudget => 'Budget de sommeil';

  @override
  String get watchMetricTimerRemaining => 'Minuteur';

  @override
  String get watchMetricBackyardBell => 'Compte à rebours de la cloche';

  @override
  String get watchMetricStormDelta => 'Tendance de tempête';

  @override
  String get watchMetricGap => 'Allure corrigée de la pente';

  @override
  String get watchMetricFluid => 'Liquide';

  @override
  String get watchLiveTitle => 'Suivre la course de la montre';

  @override
  String get watchLiveTileSubtitle =>
      'Relayer la position de votre montre vers un lien en direct';

  @override
  String get watchLiveIntro =>
      'Tant que cet écran est ouvert, votre téléphone relaie la position de la montre aux spectateurs environ une fois par seconde. Gardez le téléphone sur vous et à portée Bluetooth : quitter cet écran arrête le relais.';

  @override
  String get watchLiveStateOff => 'Non connecté';

  @override
  String get watchLiveStateConnecting => 'Connexion';

  @override
  String get watchLiveStateLive => 'En direct';

  @override
  String get watchLiveStateGap => 'Interruption';

  @override
  String get watchLiveStateLost => 'Abandon';

  @override
  String get watchLiveDetailOff => 'Rien n\'est envoyé.';

  @override
  String get watchLiveDetailSearching => 'Recherche de votre montre…';

  @override
  String get watchLiveDetailAwaitingFix =>
      'Connecté — en attente de la première position de la montre.';

  @override
  String get watchLiveDetailGap =>
      'les spectateurs voient la dernière position comme différée, pas comme actuelle';

  @override
  String get watchLiveDetailLost =>
      'Votre montre est éteinte ou hors de portée. Plus rien n\'est envoyé.';

  @override
  String get watchLiveStart => 'Démarrer le relais';

  @override
  String get watchLiveStop => 'Arrêter le relais';

  @override
  String get watchLiveRetry => 'Réessayer';

  @override
  String get watchLiveShare => 'Partager le lien en direct';

  @override
  String get watchLiveStartFailed =>
      'Impossible de démarrer la diffusion en direct — rien n\'est partagé.';

  @override
  String get watchLiveSyncAction => 'Synchroniser les courses de la montre';

  @override
  String get watchLiveSyncSubtitle =>
      'Récupère les courses enregistrées sur la montre. Le relais est suspendu pendant ce temps.';

  @override
  String pendingSyncOffline(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count modifications enregistrées sur cet appareil — synchronisation dès le retour en ligne',
      one:
          '$count modification enregistrée sur cet appareil — synchronisation dès le retour en ligne',
    );
    return '$_temp0';
  }

  @override
  String pendingSyncFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count modifications n\'ont pas été synchronisées',
      one: '$count modification n\'a pas été synchronisée',
    );
    return '$_temp0';
  }

  @override
  String get pendingSyncRetry => 'Réessayer';

  @override
  String get photoOpen => 'Ouvrir la photo';

  @override
  String get photoLightboxClose => 'Fermer la photo';

  @override
  String get photoLightboxLoading => 'Chargement de la photo…';

  @override
  String get photoLightboxError => 'Cette photo n\'a pas pu être chargée.';

  @override
  String get photoLightboxErrorHint => 'Touchez n\'importe où pour fermer.';

  @override
  String get commonLoading => 'Chargement…';

  @override
  String get commonMore => 'Plus';

  @override
  String get undoAction => 'Annuler';

  @override
  String get undoDismiss => 'Fermer';

  @override
  String get undoHint =>
      'L\'annulation reste possible pendant un court instant.';

  @override
  String get undoRestored => 'Rétabli';

  @override
  String get prefsUndoWindow => 'Délai d\'annulation';

  @override
  String get prefsUndoWindow8s => '8 secondes';

  @override
  String get prefsUndoWindow30s => '30 secondes';

  @override
  String get prefsUndoWindowManual => 'Jusqu\'à ce que je le ferme';

  @override
  String undoDismissed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count notifications supprimées',
      one: 'Notification supprimée',
    );
    return '$_temp0';
  }

  @override
  String get routeConditionsRemoved => 'Signalement supprimé';

  @override
  String get gearWearLogRemoved => 'Observation supprimée';

  @override
  String nutritionEntryRemoved(String item) {
    return 'Supprimé : $item';
  }

  @override
  String get runSocialCommentRemoved => 'Commentaire supprimé';

  @override
  String get routeDetailReviewRemoved => 'Avis supprimé';

  @override
  String get routeMarkerRemoved => 'Repère supprimé';

  @override
  String get roadbookNeedsRouteLine =>
      'Ajoutez au moins deux points à cet itinéraire pour créer un roadbook.';

  @override
  String get settingsGearUnavailable =>
      'L\'équipement n\'est pas disponible dans cette version';

  @override
  String get loadRampTitle => 'Progression de charge';

  @override
  String get loadRampRatioCaption =>
      'cette semaine vs votre moyenne sur 4 semaines';

  @override
  String get loadRampAcuteLabel => '7 derniers jours';

  @override
  String get loadRampChronicLabel => 'Moyenne hebdo (4 semaines)';

  @override
  String get loadRampBandLow => 'Faible';

  @override
  String get loadRampBandOptimal => 'Optimale';

  @override
  String get loadRampBandElevated => 'Élevée';

  @override
  String get loadRampBandHigh => 'Forte';

  @override
  String get loadRampMeaningLow =>
      'Vous courez sous votre base récente. Parfait pour un affûtage ou une semaine de récupération ; durable, c\'est du désentraînement.';

  @override
  String get loadRampMeaningOptimal =>
      'Votre semaine se situe dans la plage qui protège le mieux des blessures. Continuez à progresser à ce rythme.';

  @override
  String get loadRampMeaningElevated =>
      'Vous avez augmenté plus vite que votre base récente ne le supporte. Stabilisez cette semaine plutôt que d\'en rajouter.';

  @override
  String get loadRampMeaningHigh =>
      'C\'est une hausse brutale par rapport à votre base récente — le schéma le plus associé aux blessures. Envisagez une semaine plus légère.';

  @override
  String get loadRampTrendRamping => 'Votre charge augmente.';

  @override
  String get loadRampTrendSteady => 'Votre charge reste stable.';

  @override
  String get loadRampTrendTapering => 'Votre charge diminue.';

  @override
  String get comebackTitle => 'Retour après une coupure';

  @override
  String get comebackVerdictEasingIn => 'Reprise en douceur';

  @override
  String get comebackVerdictSteep => 'Grosse première semaine';

  @override
  String comebackLayoff(int weeks) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other: '$weeks semaines sans courir',
      one: '$weeks semaine sans courir',
    );
    return '$_temp0';
  }

  @override
  String get comebackShareCaption =>
      'cette semaine par rapport à votre semaine moyenne avant la coupure';

  @override
  String get comebackMeaningEasingIn =>
      'Cette semaine reste nettement en dessous des semaines que vous couriez avant la coupure. Reconstruire progressivement à partir d\'ici, c\'est ce qui rend le retour durable.';

  @override
  String get comebackMeaningSteep =>
      'Cette semaine dépasse déjà la moitié de ce que vous couriez avant la coupure. Votre corps a perdu la base qui rendait ces semaines routinières : une semaine plus courte maintenant coûte bien moins qu\'une rechute plus tard.';

  @override
  String get comebackThisWeekLabel => '7 derniers jours';

  @override
  String get comebackBaseLabel => 'Moyenne hebdomadaire avant la coupure';

  @override
  String get comebackFootnote =>
      'Votre courbe de charge d\'entraînement revient dès que vous enchaînez à nouveau quelques semaines régulières.';

  @override
  String get segmentCatalogueTitle => 'Segments célèbres';

  @override
  String get segmentCatalogueIntro =>
      'Des montées, des ponts et des boucles de parc sélectionnés dans le monde entier. Courez-en un et votre temps rejoint automatiquement son classement.';

  @override
  String get segmentCatalogueSearchLabel => 'Rechercher';

  @override
  String get segmentCatalogueSearchHint => 'Nom ou lieu';

  @override
  String get segmentCatalogueRegion => 'Région';

  @override
  String get segmentCatalogueAllRegions => 'Toutes les régions';

  @override
  String get segmentCatalogueSurface => 'Surface';

  @override
  String get segmentCatalogueAllSurfaces => 'Toutes les surfaces';

  @override
  String get segmentCatalogueSort => 'Trier';

  @override
  String get segmentCatalogueSortName => 'Nom';

  @override
  String get segmentCatalogueSortShortest => 'Les plus courts d\'abord';

  @override
  String get segmentCatalogueSortLongest => 'Les plus longs d\'abord';

  @override
  String get segmentCatalogueSortClimb => 'Plus de dénivelé';

  @override
  String segmentCatalogueCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count segments',
      one: '$count segment',
    );
    return '$_temp0';
  }

  @override
  String get segmentCatalogueLoadFailed =>
      'Impossible de charger le catalogue de segments.';

  @override
  String get segmentCatalogueEmpty =>
      'Aucun segment célèbre dans le catalogue pour l\'instant.';

  @override
  String get segmentCatalogueNoMatches =>
      'Aucun segment ne correspond à ces filtres — essayez de les élargir.';

  @override
  String get segmentCatalogueMap => 'Carte';

  @override
  String get segmentCatalogueMapDescription => 'Voir les segments sur la carte';

  @override
  String get segmentCatalogueBrowseAll => 'Tout parcourir';

  @override
  String get segmentCatalogueNotFoundTitle => 'Segment introuvable';

  @override
  String get segmentCatalogueNotFoundBody =>
      'Ce segment n\'est pas au catalogue ou a été retiré.';

  @override
  String get segmentCatalogueDetailFailedTitle =>
      'Impossible de charger ce segment';

  @override
  String get segmentCatalogueDetailFailedBody =>
      'Vérifiez votre connexion et réessayez.';

  @override
  String get segmentCatalogueStatDistance => 'Distance';

  @override
  String get segmentCatalogueStatElevation => 'Dénivelé positif';

  @override
  String get segmentCatalogueStatSurface => 'Surface';

  @override
  String segmentCatalogueParkCourseLink(String park) {
    return 'Parcours de parc à $park';
  }

  @override
  String get segmentCatalogueLeaderboard => 'Classement';

  @override
  String get runSurfaceTabSegments => 'Segments';

  @override
  String rateLimitCreateClub(String wait) {
    return 'Vous créez des clubs trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitCreateRoute(String wait) {
    return 'Vous créez des parcours trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitCreateReport(String wait) {
    return 'Vous envoyez des signalements trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitCreateChallenge(String wait) {
    return 'Vous créez des défis trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitJoinChallenge(String wait) {
    return 'Vous rejoignez des défis trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitAdoptPlan(String wait) {
    return 'Vous adoptez des plans trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitAdoptSessionPlan(String wait) {
    return 'Vous adoptez des plans de séance trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitAdoptGymRoutine(String wait) {
    return 'Vous adoptez des routines de renfo trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitPublishRoutine(String wait) {
    return 'Vous publiez des routines trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitSendMessage(String wait) {
    return 'Vous envoyez des messages trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitEditMessage(String wait) {
    return 'Vous modifiez des messages trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitOpenMessageRequest(String wait) {
    return 'Vous avez lancé beaucoup de demandes de message aujourd\'hui — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitGeneric(String wait) {
    return 'Vous faites cela trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitWaitSeconds(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n secondes',
      one: '$n seconde',
    );
    return '$_temp0';
  }

  @override
  String rateLimitWaitMinutes(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n minutes',
      one: '$n minute',
    );
    return '$_temp0';
  }

  @override
  String get rateLimitWaitSoon => 'un instant';

  @override
  String get challengesCreate => 'Créer un défi';

  @override
  String get challengesCreateHint =>
      'Fixez un objectif et des dates pour que d\'autres participent';

  @override
  String get challengesTitleLabel => 'Titre';

  @override
  String get challengesDescriptionLabel => 'Description';

  @override
  String get challengesMetricLabel => 'Mesure';

  @override
  String get challengesScopeLabel => 'Type';

  @override
  String get challengesGoalOptional => 'Objectif (facultatif)';

  @override
  String get challengesActivityTypeLabel => 'Activité';

  @override
  String get challengesActivityAny => 'Toutes';

  @override
  String get challengesClubLabel => 'Club';

  @override
  String get challengesClubNone => 'Ouvert (tout le monde)';

  @override
  String get challengesClubsUnread =>
      'Impossible de charger vos clubs. Un défi créé maintenant est ouvert à tout le monde.';

  @override
  String get challengesStartLabel => 'Début';

  @override
  String get challengesEndLabel => 'Fin';

  @override
  String get challengesScopeIndividual => 'Individuel';

  @override
  String get challengesScopeClubVsClub => 'Club contre club';

  @override
  String get challengesScopeGroupGoal => 'Objectif de groupe';

  @override
  String get challengesSuffixHours => 'h';

  @override
  String get challengesSuffixActivities => 'activités';

  @override
  String get challengesSuffixDays => 'jours';

  @override
  String challengesGoalPreview(String value) {
    return 'Les participants voient $value';
  }

  @override
  String challengesGoalStreakCeiling(int n) {
    return 'Cette période contient au maximum $n jours actifs.';
  }

  @override
  String get challengesErrTitle => 'Donnez un titre au défi.';

  @override
  String get challengesErrGoal => 'Objectif : saisissez un nombre positif';

  @override
  String get challengesErrWindow => 'La fin doit être postérieure au début.';

  @override
  String limitsWeightOutOfRange(String min, String max, String unit) {
    return 'Indiquez un poids entre $min et $max $unit.';
  }

  @override
  String limitsHeightOutOfRange(String min, String max) {
    return 'Indiquez une taille entre $min et $max.';
  }

  @override
  String limitsServingsOutOfRange(String min, String max) {
    return 'Indiquez un nombre de portions entre $min et $max.';
  }

  @override
  String runDetailGuidedRun(String title) {
    return 'Course guidée : $title';
  }

  @override
  String get runDetailGuidedRunUnavailable =>
      'Course guidée absente de la bibliothèque';

  @override
  String get guidedRunUseThisRun => 'Utiliser cette course';

  @override
  String get backExitRecordingTitle =>
      'Course toujours en cours d\'enregistrement';

  @override
  String get backExitRecordingBody =>
      'Quitter l\'application peut interrompre l\'enregistrement. Votre course est conservée, vous pourrez la reprendre à votre retour.';

  @override
  String get backExitRecordingLeave => 'Quitter quand même';

  @override
  String get backExitRecordingStay => 'Continuer l\'enregistrement';

  @override
  String logAlreadyOnPage(String page) {
    return 'Vous êtes déjà sur $page';
  }

  @override
  String metricAbout(String name) {
    return 'À propos de $name';
  }

  @override
  String metricVdotValue(String value) {
    return 'VDOT $value';
  }

  @override
  String get metricAgeGradeDefinition =>
      'Votre temps comparé au meilleur enregistré pour votre âge et votre sexe. Autour de 60 %, c\'est un bon niveau local ; à 80 %, le niveau national.';

  @override
  String get metricVertLabel => 'Dénivelé';

  @override
  String get metricVertDefinition =>
      'La hauteur totale que vous avez grimpée, additionnée sur toutes les montées.';

  @override
  String get metricTrimpLabel => 'TRIMP';

  @override
  String get metricTrimpDefinition =>
      'Impulsion d\'entraînement — une note de la difficulté d\'une course, d\'après sa durée et le niveau de votre fréquence cardiaque.';

  @override
  String get metricRiegelLabel => 'Formule de Riegel';

  @override
  String get metricRiegelDefinition =>
      'Une méthode standard pour prédire votre temps sur une distance à partir d\'un temps couru sur une autre.';

  @override
  String get metricE1rmLabel => '1RM est.';

  @override
  String get metricE1rmDefinition =>
      'Maximum sur une répétition — la charge la plus lourde que vous pourriez soulever une seule fois. Un 1RM estimé se calcule à partir de la charge et des répétitions d\'une série que vous avez faite, donc vous n\'avez jamais à le tester.';

  @override
  String get metricRpeDefinition =>
      'Effort perçu — à quel point une série a été dure, de 1 à 10. Un 10 signifie que vous n\'auriez pas pu faire une répétition de plus.';

  @override
  String get bleUnavailableOff =>
      'Le Bluetooth est désactivé — activez-le pour utiliser votre ceinture cardio.';

  @override
  String get bleUnavailableDenied =>
      'Threkir n\'est pas autorisé à utiliser le Bluetooth. Autorisez-le dans les réglages pour utiliser une ceinture cardio.';

  @override
  String get bleUnavailableUnsupported =>
      'Ce téléphone ne prend pas en charge le Bluetooth LE, une ceinture cardio ne peut donc pas être utilisée.';

  @override
  String get bleUnavailableLocationOff =>
      'Activez la localisation pour qu\'Android puisse rechercher votre ceinture cardio.';

  @override
  String get bleUnavailableUnknown =>
      'Le Bluetooth n\'a pas répondu. Réessayez dans un instant.';

  @override
  String get bleOpenSettings => 'Ouvrir les réglages';

  @override
  String get bleScanRetry => 'Relancer la recherche';

  @override
  String get planDetailSectionProgressTitle => 'Progression du plan';

  @override
  String get planDetailSectionProgressHint =>
      'Phases, totaux du plan, sortie longue la plus longue';

  @override
  String get planDetailSectionRulesTitle => 'Règles du plan';

  @override
  String get planDetailSectionRulesHint => 'Ce que ce plan respecte';

  @override
  String get planDetailSectionCalendarTitle => 'Calendrier';

  @override
  String get planDetailSectionCalendarHint => 'Chaque séance à sa date réelle';

  @override
  String get planDetailSectionWeeksTitle => 'Semaine par semaine';

  @override
  String planDetailSectionWeeksHint(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Les $n semaines, jour par jour',
      one: '$n semaine, jour par jour',
    );
    return '$_temp0';
  }

  @override
  String get planDetailSectionShareTitle => 'Partager et publier';

  @override
  String get planDetailSectionShareHint =>
      'Modèle de club et bibliothèque publique de plans';

  @override
  String get confirmAgeHeading => 'Encore une étape';

  @override
  String get confirmAgeLede =>
      'Avant de commencer, confirmez quelques points. On ne le fait qu\'une fois par compte – ça ne réapparaîtra plus.';

  @override
  String get confirmAgeContinue => 'Continuer';

  @override
  String get confirmAgeBackHint =>
      'Confirmez les deux pour continuer, ou déconnectez-vous pour quitter.';

  @override
  String get confirmAgeRecordError =>
      'Impossible d\'enregistrer le consentement.';

  @override
  String get avatarCropTitle => 'Ajuster la photo de profil';

  @override
  String get avatarCropHint =>
      'Faites glisser pour repositionner. Pincez ou utilisez le curseur pour zoomer.';

  @override
  String get avatarCropRotateLeft => 'Pivoter à gauche';

  @override
  String get avatarCropRotateRight => 'Pivoter à droite';

  @override
  String get avatarCropZoom => 'Zoom';

  @override
  String get avatarCropConfirm => 'Utiliser la photo';

  @override
  String get avatarCropLoading => 'Chargement de la photo…';

  @override
  String get avatarCropLoadFailed =>
      'Impossible d\'ouvrir cette image. Essayez un JPEG, PNG ou WebP.';

  @override
  String get avatarCropPreparing => 'Préparation de la photo…';

  @override
  String get dashboardLeadTitle => 'Votre semaine';

  @override
  String get dashboardLeadEmpty => 'Aucune course pour l\'instant';

  @override
  String dashboardLeadVsPlan(String done, String target) {
    return '$done sur $target prévus';
  }

  @override
  String dashboardLeadVsGoal(String done, String target) {
    return '$done sur votre objectif hebdomadaire de $target';
  }

  @override
  String dashboardLeadVsGoalRuns(int done, int target) {
    String _temp0 = intl.Intl.pluralLogic(
      target,
      locale: localeName,
      other: '$done sur $target activités, votre objectif hebdomadaire',
      one: '$done sur $target activité, votre objectif hebdomadaire',
    );
    return '$_temp0';
  }

  @override
  String dashboardLeadVsAverage(int weeks, String avg) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other:
          'Votre moyenne hebdomadaire sur les $weeks dernières semaines : $avg',
      one: 'La semaine dernière : $avg',
      zero: 'Votre moyenne hebdomadaire : $avg',
    );
    return '$_temp0';
  }

  @override
  String get dashboardLeadPlanProgressAria =>
      'Distance de la semaine par rapport à votre plan';

  @override
  String get dashboardLeadGoalProgressAria =>
      'Progression de la semaine par rapport à votre objectif hebdomadaire';

  @override
  String get dashboardLeadNextSession => 'Prochaine séance';

  @override
  String get dashboardLeadToday => 'Aujourd\'hui';

  @override
  String get dashboardLeadTomorrow => 'Demain';

  @override
  String get dashboardLeadNoNextSession =>
      'Aucune autre séance n\'est prévue dans votre plan.';

  @override
  String planFinishTitle(String name) {
    return '$name est terminé';
  }

  @override
  String planFinishBody(String date) {
    return 'Son dernier jour était le $date. Terminez-le pour le ranger dans vos plans terminés.';
  }

  @override
  String get planFinishAction => 'Terminer le plan';

  @override
  String get planFinishFinishing => 'Finalisation…';

  @override
  String planFinishDone(String name) {
    return '$name est maintenant dans vos plans terminés.';
  }

  @override
  String get planFinishFailed => 'Impossible de terminer le plan. Réessayez.';

  @override
  String get runRaceStopTitle => 'Course en pause';

  @override
  String get runRaceStopBody =>
      'Le chrono de la course continue de tourner. Reprenez pour continuer ou terminez la course maintenant.';

  @override
  String get runRaceStopBodyDnf =>
      'Vous avez parcouru moins de 90 % du parcours : terminer maintenant enregistre un abandon (DNF).';

  @override
  String get runRaceResume => 'Reprendre la course';

  @override
  String get runRaceFinish => 'Terminer la course';

  @override
  String get runRaceFinishDnf => 'Terminer en abandon (DNF)';

  @override
  String runRaceFinishedAuto(String time) {
    return 'Arrivée ! Temps officiel $time';
  }

  @override
  String get runRaceFinishRecorded => 'Arrivée enregistrée';

  @override
  String get runRaceEnded =>
      'L\'organisateur a clôturé la course. Votre activité continue d\'être enregistrée, mais aucun résultat ne sera envoyé.';

  @override
  String get runRaceLateStart =>
      'Départ tardif : vous êtes parti plus de 5 minutes après le GO ou loin de la ligne de départ.';

  @override
  String get eventCoursesTitle => 'Parcours';

  @override
  String get eventCoursesLoadFailed =>
      'Impossible de charger les parcours de cet événement.';

  @override
  String get eventCoursePickTitle => 'Choisissez votre parcours';

  @override
  String get eventChangeCourse => 'Changer de parcours';

  @override
  String get eventYourCourse => 'Votre parcours';

  @override
  String get eventCourseChangeFailed =>
      'Impossible d\'enregistrer votre parcours. Réessayez.';

  @override
  String eventResultChipTime(String time) {
    return 'Temps réel $time';
  }

  @override
  String get eventResultsOtherCourse => 'Autres résultats';

  @override
  String get eventFinishMethodManual => 'Manuel';

  @override
  String get eventFinishMethodHost => 'Organisateur';

  @override
  String get helpTitle => 'Aide';

  @override
  String get helpSettingsSubtitle =>
      'Comment fonctionnent les compétitions, les cours, les clubs et l\'app';

  @override
  String get helpSearchHint => 'Rechercher dans l\'aide';

  @override
  String get helpSearchClear => 'Effacer la recherche';

  @override
  String get helpAudienceLabel => 'Afficher les guides pour';

  @override
  String get helpAudienceAll => 'Tous';

  @override
  String get helpAudienceRunner => 'Coureurs';

  @override
  String get helpAudienceOrganiser => 'Organisateurs';

  @override
  String get helpAudienceParticipant => 'Participants';

  @override
  String get helpAudienceSpectator => 'Spectateurs';

  @override
  String get helpAudienceInstructor => 'Instructeurs';

  @override
  String get helpAudienceClubAdmin => 'Admins de club';

  @override
  String get helpCategoryRaces => 'Compétitions';

  @override
  String get helpCategoryPaidClasses => 'Cours payants';

  @override
  String get helpCategoryInstructors => 'Instructeurs';

  @override
  String get helpCategoryClubs => 'Clubs';

  @override
  String get helpCategoryRunning => 'Course à pied';

  @override
  String get helpCategoryAccount => 'Compte';

  @override
  String get helpCategoryOther => 'Autres guides';

  @override
  String get helpRequiresPro => 'Nécessite Pro';

  @override
  String get helpRequiresClubAdmin => 'Réservé aux admins de club';

  @override
  String get helpRequiresRaceDirector => 'Réservé aux directeurs de course';

  @override
  String get helpRequiresStripeConnected =>
      'Nécessite un compte Stripe connecté';

  @override
  String get helpRequiresPaidRailLive =>
      'L\'inscription payante doit être activée';

  @override
  String get helpPlatformsLabel => 'Disponible sur';

  @override
  String get helpPlatformWeb => 'Web';

  @override
  String get helpPlatformAndroid => 'Android';

  @override
  String get helpPlatformIos => 'iPhone';

  @override
  String get helpPlatformWear => 'Wear OS';

  @override
  String get helpPlatformAppleWatch => 'Apple Watch';

  @override
  String get helpNoteTip => 'Astuce';

  @override
  String get helpNoteCaution => 'Attention';

  @override
  String get helpRelated => 'Guides associés';

  @override
  String get helpResultsHeader => 'Résultats';

  @override
  String get helpNoResultsTitle => 'Aucun guide correspondant';

  @override
  String get helpNoResultsBody =>
      'Essayez un autre mot ou affichez les guides pour tous.';

  @override
  String get helpLoading => 'Chargement des guides';

  @override
  String get helpUnavailable => 'Impossible de charger les guides d\'aide.';

  @override
  String get helpGuideMissing => 'Ce guide n\'est pas disponible.';

  @override
  String get helpGuideInEnglish =>
      'Ce guide n\'a pas encore été traduit dans votre langue : il est donc affiché en anglais.';

  @override
  String get helpHowThisWorks => 'Comment ça marche';

  @override
  String get helpForThisScreen => 'Guides pour cet écran';

  @override
  String get helpBrowseAll => 'Parcourir tous les guides';

  @override
  String helpStepLabel(int n) {
    return 'Étape $n';
  }

  @override
  String get infoTipReadGuide => 'Lire le guide';

  @override
  String eventRaceEndConfirmBodyDnf(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Terminer la course ? $count coureurs partis n\'ont pas de résultat et seront marqués DNF. Cette action est irréversible.',
      one:
          'Terminer la course ? $count coureur parti n\'a pas de résultat et sera marqué DNF. Cette action est irréversible.',
    );
    return '$_temp0';
  }

  @override
  String get eventResultPending => 'En attente';

  @override
  String eventResultActions(String name) {
    return 'Actions sur le résultat de $name';
  }

  @override
  String get eventResultApprove => 'Approuver';

  @override
  String get eventResultUnverify => 'Retirer la validation';

  @override
  String get eventResultEdit => 'Modifier';

  @override
  String eventResultEditTitle(String name) {
    return 'Modifier le résultat : $name';
  }

  @override
  String get eventResultEditHelp =>
      'Votre modification remplace ce temps au classement et est marquée comme modifiée par l\'organisateur.';

  @override
  String get eventResultEditTime => 'Temps (h:mm:ss)';

  @override
  String get eventResultEditStatus => 'Statut';

  @override
  String get eventResultStatusFinished => 'Arrivé';

  @override
  String get eventResultStatusDnf => 'DNF';

  @override
  String get eventResultStatusDns => 'DNS';

  @override
  String get eventResultEditSave => 'Enregistrer le résultat';

  @override
  String get eventResultEditTimeInvalid =>
      'Saisissez un temps d\'arrivée comme 42:10 ou 1:02:03.';

  @override
  String eventResultActionFailed(String error) {
    return 'Impossible de mettre à jour le résultat : $error';
  }

  @override
  String get eventCancelOccurrence => 'Annuler cette occurrence';

  @override
  String get eventCancelEvent => 'Annuler l\'événement';

  @override
  String get eventCancelSeries => 'Annuler toute la série';

  @override
  String get eventCancelOccurrenceBody =>
      'Seule cette occurrence est annulée — le reste de la série n\'est pas affecté. Toutes les personnes ayant répondu (présent, peut-être ou en liste d\'attente) sont prévenues.';

  @override
  String get eventCancelEventBody =>
      'L\'événement est annulé. Toutes les personnes ayant répondu (présent, peut-être ou en liste d\'attente) sont prévenues.';

  @override
  String get eventCancelSeriesBody =>
      'La série s\'arrête maintenant et aucune occurrence ultérieure n\'est prévue. Chaque occurrence à venir à laquelle quelqu\'un a répondu est annulée, et les personnes concernées sont prévenues.';

  @override
  String get eventCancelPaidNote =>
      'Toute personne ayant payé est remboursée intégralement, quelle que soit la politique de remboursement.';

  @override
  String get eventCancelReasonLabel => 'Motif (facultatif)';

  @override
  String get eventCancelKeep => 'Conserver';

  @override
  String eventCancelRefundsStarted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Annulé. $count personnes inscrites sont remboursées intégralement.',
      one: 'Annulé. $count personne inscrite est remboursée intégralement.',
    );
    return '$_temp0';
  }

  @override
  String eventCancelRefundsIncomplete(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count remboursements n\'ont pas pu être lancés',
      one: '$count remboursement n\'a pas pu être lancé',
    );
    return 'Annulé, mais $_temp0. Utilisez « Rembourser maintenant » sur cette page pour réessayer.';
  }

  @override
  String get eventRefundsTitle => 'Remboursements';

  @override
  String eventRefundsOwed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count personnes inscrites n\'ont pas encore été remboursées',
      one: '$count personne inscrite n\'a pas encore été remboursée',
    );
    return '$_temp0.';
  }

  @override
  String eventRefundsSecond(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count paiements en trop pour des places déjà payées n\'ont pas encore été remboursés',
      one:
          '$count paiement en trop pour une place déjà payée n\'a pas encore été remboursé',
    );
    return '$_temp0. Vous n\'avez rien à faire.';
  }

  @override
  String eventRefundsInFlight(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count remboursements sont en cours',
      one: '$count remboursement est en cours',
    );
    return '$_temp0.';
  }

  @override
  String eventRefundsReturned(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count remboursements ont été renvoyés par la banque et doivent',
      one: '$count remboursement a été renvoyé par la banque et doit',
    );
    return '$_temp0 encore être restitués autrement.';
  }

  @override
  String eventRefundsDropped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count personnes inscrites ont',
      one: '$count personne inscrite a',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'remboursées',
      one: 'remboursée',
    );
    return '$_temp0 payé pour cette date, qui n\'est plus au programme, sans être $_temp1. Remettez la date au programme ou remboursez maintenant.';
  }

  @override
  String eventRefundsSettled(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count paiements ont été réglés',
      one: '$count paiement a été réglé',
    );
    return '$_temp0 manuellement. Il n\'y a plus rien à rembourser.';
  }

  @override
  String eventRefundsDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count remboursements sont terminés',
      one: '$count remboursement est terminé',
    );
    return '$_temp0.';
  }

  @override
  String get eventRefundsAuto => 'Nous réessayons toutes les heures.';

  @override
  String get eventRefundsRetry => 'Rembourser maintenant';

  @override
  String get eventRefundsRetrying => 'Remboursement…';

  @override
  String eventRefundsConfirmTitle(int count, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count personnes qui ont payé',
      one: '$count personne qui a payé',
    );
    return 'Rembourser $_temp0 pour le $date ?';
  }

  @override
  String get eventRefundsConfirmBody =>
      'Cette action est irréversible. Si vous voulez que ces personnes gardent leur place, remettez plutôt la date au programme.';

  @override
  String eventRefundsStarted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count personnes inscrites sont remboursées',
      one: '$count personne inscrite est remboursée',
    );
    return '$_temp0 intégralement.';
  }

  @override
  String eventRefundsReturnedByHand(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count personnes inscrites avaient déjà été remboursées',
      one: '$count personne inscrite avait déjà été remboursée',
    );
    return '$_temp0 par un autre moyen.';
  }

  @override
  String eventRefundsIncomplete(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count remboursements n\'ont pas pu être lancés',
      one: '$count remboursement n\'a pas pu être lancé',
    );
    return '$_temp0. Utilisez « Rembourser maintenant » pour réessayer.';
  }

  @override
  String get eventRefundsDateBackOn =>
      'Cette date est de nouveau maintenue : rien n\'a été remboursé.';

  @override
  String eventRefundsStopped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count remboursements n\'ont pas été envoyés',
      one: '$count remboursement n\'a pas été envoyé',
    );
    return 'Cette date est de nouveau maintenue : $_temp0.';
  }

  @override
  String get eventRefundsEventGone =>
      'Cet événement a été supprimé ou vous ne pouvez plus le voir. Rien n\'a été remboursé.';

  @override
  String get eventRefundsUnavailable =>
      'Les paiements ne sont pas disponibles pour le moment : rien n\'a été remboursé.';

  @override
  String get eventRefundsNotOrganiser =>
      'Seuls les organisateurs de ce club peuvent rembourser une date.';

  @override
  String get eventRefundsFailed =>
      'Impossible de lancer les remboursements : rien n\'a été remboursé. Veuillez réessayer.';

  @override
  String get eventRefundsLoadFailed =>
      'Impossible de vérifier les remboursements de cet événement.';

  @override
  String get eventCancelledToast => 'Annulé.';

  @override
  String get eventSeriesCancelledToast => 'Série annulée.';

  @override
  String get eventCancelNotConfigured =>
      'Il y a des inscriptions payées et les paiements ne sont pas disponibles pour le moment : l\'annulation n\'est donc pas encore possible. Rien n\'a été modifié.';

  @override
  String get eventCancelNotOrganiser =>
      'Seuls les organisateurs de ce club peuvent annuler une occurrence.';

  @override
  String get eventCancelFailed => 'Impossible d\'annuler. Veuillez réessayer.';

  @override
  String get eventReinstateOccurrence => 'Rétablir cette occurrence';

  @override
  String get eventReinstateEvent => 'Rétablir cet événement';

  @override
  String get eventReinstateFailed => 'Impossible de rétablir cette occurrence';

  @override
  String get eventEventCancelled => 'Cet événement a été annulé.';

  @override
  String get eventSeriesWasCancelled => 'Cette série a été annulée.';

  @override
  String eventPaymentReturnedFull(String price) {
    return 'L\'événement était complet au moment de votre paiement : nous vous rendons vos $price. L\'argent peut mettre quelques jours à arriver.';
  }

  @override
  String eventPaymentReturnedCalledOff(String price) {
    return 'Cet événement a été annulé : nous vous rendons vos $price. L\'argent peut mettre quelques jours à arriver.';
  }

  @override
  String eventPaymentReturnedAlreadyPaid(String price) {
    return 'Vous aviez déjà payé cet événement : nous vous rendons votre second paiement de $price. L\'argent peut mettre quelques jours à arriver.';
  }

  @override
  String eventWaitlistOfferHeld(String time) {
    return 'Une place vous est réservée jusqu\'à $time. Payez pour l\'obtenir, sinon elle revient à la personne suivante sur la liste d\'attente.';
  }

  @override
  String get eventWaitlistOfferClaimHint => 'Le paiement se fait sur le web.';

  @override
  String get eventWaitlistOfferClaim => 'Réserver sur le web';

  @override
  String get eventFormCapacity => 'Capacité';

  @override
  String get eventFormCapacityHint =>
      'Une fois ce nombre de participants atteint, la personne suivante passe sur liste d\'attente au lieu d\'être refusée. Laissez vide pour aucune limite.';

  @override
  String get eventFormErrCapacity =>
      'Saisissez un nombre entier supérieur ou égal à 1, ou laissez le champ vide.';

  @override
  String get eventFormEndsOn => 'Se termine le';

  @override
  String get eventFormEndsOnNone => 'Pas de date de fin';

  @override
  String get eventFormEndsOnClear => 'Effacer la date de fin';

  @override
  String get eventFormEndAfter => 'Se termine après';

  @override
  String get eventFormRepeatEndHint =>
      'Où s\'arrête la série. Renseignez l\'un, l\'autre ou les deux : le premier atteint l\'emporte. Si les deux restent vides, elle se répète indéfiniment.';

  @override
  String get eventFormErrCount =>
      'Saisissez un nombre entier entre 1 et 520, ou laissez le champ vide.';

  @override
  String get eventFormSessionPlan => 'Plan de séance';

  @override
  String get eventFormSessionPlanNone => 'Aucun';

  @override
  String get eventFormSessionPlanEmpty =>
      'Aucun plan de séance pour le moment. Créez-en un sur le web.';

  @override
  String get eventFormSessionPlansLoadFailed =>
      'Impossible de charger vos plans de séance.';

  @override
  String get eventFormCharge => 'Faire payer cet événement';

  @override
  String get eventFormChargeHint =>
      'Prélève des frais à l\'inscription. L\'argent arrive sur votre propre compte de versement, pas sur celui du club, et seul un événement en présentiel peut facturer.';

  @override
  String get eventFormChargeNeedsPayout =>
      'Configurez les versements sur le web pour faire payer vos événements.';

  @override
  String get eventFormPayoutLoadFailed =>
      'Impossible de charger votre compte de versement.';

  @override
  String get eventFormPrice => 'Prix';

  @override
  String get eventFormCurrency => 'Devise';

  @override
  String get eventFormErrPrice => 'Saisissez un prix d\'au moins 0,50.';

  @override
  String get eventFormErrCurrency =>
      'Utilisez un code de devise à trois lettres, comme EUR.';

  @override
  String get eventFormSalesClose =>
      'Clôturer les ventes (minutes avant le début)';

  @override
  String get eventFormSalesCloseHint =>
      'Combien de temps avant le début les inscriptions ferment. Zéro les laisse ouvertes jusqu\'à l\'heure de départ.';

  @override
  String get eventFormErrSalesClose =>
      'Saisissez un nombre entier de minutes entre 0 et 10080.';

  @override
  String get eventFormRefundPolicy => 'Politique de remboursement';

  @override
  String get eventFormRefundFullUntilStart =>
      'Remboursement intégral jusqu\'à l\'heure de début';

  @override
  String get eventFormRefundFullUntil24h =>
      'Remboursement intégral jusqu\'à 24 h avant';

  @override
  String get eventFormRefundNone => 'Aucun remboursement';

  @override
  String get eventFormPricingFailed =>
      'Événement créé, mais l\'enregistrement du prix a échoué. Définissez le prix depuis la page de l\'événement sur le web.';

  @override
  String get eventFormSessionPlanFailed =>
      'Événement créé, mais le plan de séance n\'a pas pu être associé. Associez-le depuis la page de l\'événement.';

  @override
  String get eventFormGymRoutine => 'Routine de gym';

  @override
  String get eventFormGymRoutineNone => 'Aucune';

  @override
  String get eventFormGymRoutineHint =>
      'Un modèle de routine de ce club. Les participants enregistrent le cours prérempli à partir de celui-ci. Un cours porte une routine ou un plan de séance, pas les deux.';

  @override
  String get eventFormGymRoutineEmpty =>
      'Ce club n\'a pas encore de modèle de routine. Publiez d\'abord une routine dans le club.';

  @override
  String get eventFormGymRoutinesLoadFailed =>
      'Impossible de charger les routines de gym de ce club.';

  @override
  String get eventFormGymRoutineFailed =>
      'Événement créé, mais la routine n\'a pas pu être associée. Associez-la depuis la page de l\'événement.';

  @override
  String get clubEventGymRoutineTitle => 'Routine du cours';

  @override
  String get clubEventGymRoutineAttach => 'Associer une routine';

  @override
  String get clubEventGymRoutineNone => 'Aucune routine associée.';

  @override
  String get clubEventGymRoutineLoadFailed =>
      'Impossible de charger la routine du cours.';

  @override
  String get clubEventAttachedUnnamed => 'Élément actuellement associé';

  @override
  String clubEventGymRoutineSets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count séries',
      one: '1 série',
    );
    return '$_temp0';
  }

  @override
  String get clubEventGymRoutineSave => 'Enregistrer';

  @override
  String get clubEventGymRoutineSaved => 'Routine du cours mise à jour.';

  @override
  String get clubEventGymRoutineSaveFailed =>
      'Impossible de mettre à jour la routine du cours.';

  @override
  String get clubEventGymRoutineReplacesPlan =>
      'Associer une routine retire le plan de séance — un cours porte l\'un ou l\'autre.';

  @override
  String get clubEventSessionPlanTitle => 'Séquence de la séance';

  @override
  String get clubEventSessionPlanAttach => 'Associer à un événement de cours';

  @override
  String get clubEventSessionPlanSave => 'Enregistrer';

  @override
  String get clubEventSessionPlanSaved => 'Plan de séance mis à jour.';

  @override
  String get clubEventSessionPlanSaveFailed =>
      'Impossible de mettre à jour le plan de séance.';

  @override
  String get clubEventSessionPlanReplacesRoutine =>
      'Associer un plan de séance retire la routine de gym — un cours porte l\'un ou l\'autre.';

  @override
  String get audienceTitle => 'Qui peut voir ceci';

  @override
  String get audienceLevelPrivate => 'Moi uniquement';

  @override
  String get audienceLevelPrivateHint =>
      'Personne d\'autre ne peut l\'ouvrir. Votre coach, si vous en avez un, peut toujours ouvrir vos courses.';

  @override
  String get audienceLevelFollowers => 'Abonnés';

  @override
  String get audienceLevelFollowersHint =>
      'Les personnes qui vous suivent peuvent l\'ouvrir via un lien. Il n\'apparaît ni dans les fils, ni dans les notifications, ni dans la recherche.';

  @override
  String get audienceLevelSpecific => 'Personnes choisies';

  @override
  String get audienceLevelSpecificHint =>
      'Seules les personnes que vous choisissez peuvent l\'ouvrir. Vous pouvez arrêter le partage avec n\'importe qui à tout moment.';

  @override
  String get audienceLevelPublic => 'Public';

  @override
  String get audienceLevelPublicHint =>
      'Toute personne disposant du lien peut l\'ouvrir, et il peut apparaître dans les fils et la recherche.';

  @override
  String get audienceClipNote =>
      'Tout le monde sauf vous voit la carte sans vos zones de confidentialité.';

  @override
  String get audienceSharedWith => 'Partagé avec';

  @override
  String get audienceSharedWithNobody =>
      'Partagé avec personne pour l\'instant.';

  @override
  String audienceRevokeTooltip(String name) {
    return 'Arrêter le partage avec $name';
  }

  @override
  String audienceRevoked(String name) {
    return '$name ne peut plus l\'ouvrir.';
  }

  @override
  String audienceRevokeFailed(String error) {
    return 'Impossible d\'arrêter le partage : $error';
  }

  @override
  String get audienceAddPeople => 'Ajouter des personnes';

  @override
  String get audienceSearchHint =>
      'Rechercher des personnes que vous suivez ou qui vous suivent';

  @override
  String get audienceShareAction => 'Partager';

  @override
  String get audienceAlreadyShared => 'Partagé';

  @override
  String audienceShared(String name) {
    return '$name peut maintenant l\'ouvrir.';
  }

  @override
  String audienceShareFailed(String error) {
    return 'Impossible de partager : $error';
  }

  @override
  String get audienceLoadFailed =>
      'Impossible de charger les personnes avec qui c\'est partagé.';

  @override
  String get audiencePeopleLoadFailed =>
      'Impossible de charger les personnes avec qui vous pouvez partager.';

  @override
  String get audienceNoPeople =>
      'Vous pouvez partager avec les personnes que vous suivez ou qui vous suivent, et vous n\'en avez pas encore.';

  @override
  String get audienceNoMatches => 'Personne ne correspond à ce nom.';

  @override
  String get audienceRetry => 'Réessayer';

  @override
  String audienceUpdateFailed(String error) {
    return 'Impossible de modifier qui peut voir ceci : $error';
  }

  @override
  String get audienceUpdated => 'Visibilité mise à jour.';

  @override
  String get audienceRevokeAllTitle =>
      'Arrêter le partage avec tout le monde ?';

  @override
  String get audienceRevokeAllBody =>
      'Toutes les personnes avec qui vous l\'avez partagé ne pourront plus l\'ouvrir.';

  @override
  String get audienceRevokeAllConfirm => 'Moi uniquement';

  @override
  String get audienceShareLink => 'Lien de partage';

  @override
  String get audienceSharedWithYou => 'Partagé avec vous';

  @override
  String get audienceSharedWithYouHint =>
      'Partagé avec vous. Ce n\'est pas public : seules les personnes avec qui c\'est partagé peuvent l\'ouvrir.';

  @override
  String liveRunnerHandle(String slug) {
    return 'Coureur #$slug';
  }

  @override
  String get liveRunnerAnonymous => 'Coureur';

  @override
  String get logMoreTitle => 'Plus d\'options';

  @override
  String get logMoreLongPressHint => 'afficher plus d\'options';

  @override
  String get logMoreTodaysWorkout => 'Démarrer la séance du jour';

  @override
  String get runnerMenuFollowRoute => 'Suivre un parcours';

  @override
  String get runnerMenuAllRoutes => 'Tous les parcours…';

  @override
  String runnerMenuFollowRouteNamed(String name) {
    return 'Suivre $name';
  }

  @override
  String runnerMenuWorkoutSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count étapes',
      one: '$count étape',
    );
    return '$_temp0';
  }

  @override
  String get messagesTitle => 'Messages';

  @override
  String get messagesEmptyTitle => 'Aucune conversation pour l\'instant';

  @override
  String get messagesEmptyBody =>
      'Ouvrez le profil d\'un coureur et touchez Message pour démarrer une conversation.';

  @override
  String get messagesNewMessage => 'Nouveau message';

  @override
  String get messagesNewMessageNobody =>
      'Personne à qui écrire pour l\'instant. Vous pouvez écrire aux personnes que vous suivez ou qui vous suivent.';

  @override
  String get messagesNewMessageLoadFailed =>
      'Impossible de charger les personnes à qui vous pouvez écrire.';

  @override
  String get messagesLoadError => 'Impossible de charger vos conversations.';

  @override
  String get messagesThreadLoadError =>
      'Impossible de charger cette conversation.';

  @override
  String messagesYouPrefixed(String body) {
    return 'Vous : $body';
  }

  @override
  String messagesUnreadCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count messages non lus',
      one: '$count message non lu',
    );
    return '$_temp0';
  }

  @override
  String get messagesThreadEmpty =>
      'Aucun message pour l\'instant. Dites bonjour.';

  @override
  String get messagesComposerHint => 'Message…';

  @override
  String get messagesSend => 'Envoyer';

  @override
  String get messagesSending => 'Envoi…';

  @override
  String get messagesSendFailed =>
      'Impossible d\'envoyer votre message. Réessayez.';

  @override
  String get messagesSendNotAllowed =>
      'Vous pouvez écrire aux personnes que vous suivez ou qui vous suivent, ou à quelqu\'un avec qui vous partagez un club ou un événement, sauf si l\'un de vous a bloqué l\'autre.';

  @override
  String get messagesLoadEarlier => 'Charger les messages précédents';

  @override
  String get messagesLoadEarlierFailed =>
      'Impossible de charger les messages précédents.';

  @override
  String get messagesViewProfile => 'Voir le profil';

  @override
  String get messagesRouteEyebrow => 'Itinéraire';

  @override
  String get messagesRouteUntitled => 'Itinéraire sans titre';

  @override
  String get messagesRouteUnavailable =>
      'Cet itinéraire n\'est plus accessible pour vous.';

  @override
  String get messagesRouteLoading => 'Chargement de l\'itinéraire';

  @override
  String get messagesDeletedAccount => 'Compte supprimé';

  @override
  String get messagesDeletedAccountClosed =>
      'Ce compte a été supprimé. Vous pouvez toujours lire les messages que vous avez envoyés, mais vous ne pouvez pas répondre.';

  @override
  String get messagesUnsentPlaceholder => 'Message retiré';

  @override
  String messagesSeenAt(String time) {
    return 'Vu $time';
  }

  @override
  String get messagesUnsend => 'Retirer';

  @override
  String get messagesUnsendConfirmTitle => 'Retirer ce message ?';

  @override
  String get messagesUnsendConfirmBody =>
      'Le texte sera supprimé pour vous deux. Cette action est irréversible. Si le message a déjà été signalé, le signalement en conserve une copie.';

  @override
  String get messagesUnsendFailed => 'Impossible de retirer le message.';

  @override
  String get messagesEdit => 'Modifier';

  @override
  String get messagesEdited => 'Modifié';

  @override
  String get messagesEditTitle => 'Modifier le message';

  @override
  String get messagesEditSave => 'Enregistrer';

  @override
  String get messagesEditFailed => 'Impossible de modifier le message.';

  @override
  String get messagesEditClosed => 'Ce message ne peut plus être modifié.';

  @override
  String get messagesReport => 'Signaler';

  @override
  String get messagesOptionsHint => 'afficher les options du message';

  @override
  String get messagesBlock => 'Bloquer';

  @override
  String get messagesUnblock => 'Débloquer';

  @override
  String get messagesBlockConfirmBody =>
      'Aucun de vous deux ne pourra écrire à l\'autre, et cette personne ne pourra plus vous suivre, donner de kudos à vos courses ni les commenter. Tout abonnement entre vous, dans un sens comme dans l\'autre, sera supprimé, et le déblocage ne le rétablira pas.';

  @override
  String messagesBlockedNotice(String name) {
    return 'Vous avez bloqué $name : aucun de vous deux ne peut donc écrire à l\'autre.';
  }

  @override
  String get messagesMute => 'Mettre en sourdine';

  @override
  String get messagesUnmute => 'Réactiver les notifications';

  @override
  String get messagesArchive => 'Archiver';

  @override
  String get messagesUnarchive => 'Désarchiver';

  @override
  String get messagesDeleteConversation => 'Supprimer la conversation';

  @override
  String get messagesConversationDeleted => 'Conversation supprimée';

  @override
  String get messagesConversationDeletedNotice =>
      'Vous avez supprimé cette conversation pour vous. L\'autre personne garde sa copie, et un nouveau message la fera réapparaître.';

  @override
  String get messagesConversationDeletedNoticeDeletedAccount =>
      'Vous avez supprimé cette conversation. L\'autre compte n\'existe plus, donc rien ne la fera réapparaître, et les messages sont effacés sous 24 heures.';

  @override
  String messagesConversationActionFailed(String error) {
    return 'Impossible de mettre à jour la conversation : $error';
  }

  @override
  String messagesArchivedCount(int count) {
    return 'Archivées ($count)';
  }

  @override
  String get messagesBackToInbox => 'Retour à la boîte de réception';

  @override
  String get messagesRequestCapReached =>
      'Vous pouvez envoyer jusqu\'à 3 messages tant que votre demande n\'est pas acceptée.';

  @override
  String messagesRequestsCount(int count) {
    return 'Demandes ($count)';
  }

  @override
  String messagesRequestNotice(String name) {
    return '$name souhaite vous écrire. Cette personne ne saura pas que vous l\'avez lu, sauf si vous acceptez.';
  }

  @override
  String get messagesRequestAccept => 'Accepter';

  @override
  String get messagesRequestDecline => 'Refuser';

  @override
  String get messagesRequestDeclineConfirmTitle => 'Refuser cette demande ?';

  @override
  String get messagesRequestDeclineConfirmMessage =>
      'Ses messages quittent vos demandes, et cette personne ne pourra plus vous écrire, sauf si vous lui écrivez d\'abord. Elle n\'en sera pas informée.';

  @override
  String get messagesRequestAcceptedToast => 'Demande acceptée';

  @override
  String get messagesRequestDeclinedToast => 'Demande refusée';

  @override
  String messagesRequestActionFailed(String error) {
    return 'Impossible de mettre à jour la demande : $error';
  }

  @override
  String get messagesMutedMark => 'En sourdine';

  @override
  String get messagesMutedToast =>
      'En sourdine. Vous ne serez pas notifié des nouveaux messages ici.';

  @override
  String get messagesArchivedToast =>
      'Archivée. Un nouveau message la ramènera dans votre boîte de réception.';

  @override
  String get messagesMarkUnread => 'Marquer comme non lue';

  @override
  String get messagesMarkedUnreadToast =>
      'Marquée comme non lue. Elle reste mise en évidence dans votre boîte de réception jusqu\'à ce que vous l\'ouvriez.';

  @override
  String get profileMessage => 'Message';

  @override
  String get routeDetailSendToFollower => 'Envoyer à un abonné';

  @override
  String get routeDetailSendDmTitle => 'Envoyer cet itinéraire';

  @override
  String get routeDetailSendDmIntro =>
      'Choisissez quelqu\'un que vous suivez ou qui vous suit. Le lien de l\'itinéraire arrivera dans votre conversation.';

  @override
  String get routeDetailSendDmLinkNote =>
      'Cette personne reçoit le lien de partage public : quiconque le reçoit ensuite peut aussi l\'ouvrir.';

  @override
  String get routeDetailSendDmPrivateNote =>
      'Il reste privé : seule la personne à qui vous l\'envoyez peut ouvrir le lien, et vous pouvez arrêter le partage à tout moment.';

  @override
  String get routeDetailSendDmSearchPlaceholder => 'Rechercher des personnes';

  @override
  String get routeDetailSendDmLoadFailed =>
      'Impossible de charger la liste des destinataires possibles.';

  @override
  String get routeDetailSendDmEmpty =>
      'Vous ne suivez encore personne et personne ne vous suit.';

  @override
  String get routeDetailSendDmNoMatches =>
      'Aucune personne ne correspond à cette recherche.';

  @override
  String get routeDetailSendDmRelationMutual => 'Vous vous suivez mutuellement';

  @override
  String get routeDetailSendDmRelationFollowsYou => 'Vous suit';

  @override
  String get routeDetailSendDmRelationYouFollow => 'Vous suivez cette personne';

  @override
  String get routeDetailSendDmSend => 'Envoyer';

  @override
  String get routeDetailSendDmSending => 'Envoi…';

  @override
  String routeDetailSendDmSent(String name) {
    return 'Itinéraire envoyé à $name.';
  }

  @override
  String get routeDetailSendDmOpenThread => 'Ouvrir la conversation';

  @override
  String get routeDetailSendDmDone => 'Terminé';

  @override
  String get runPhotosRaceGalleryShow => 'Afficher sur la page de l\'épreuve';

  @override
  String get runPhotosRaceGalleryHide => 'Retirer de la page de l\'épreuve';

  @override
  String get runPhotosRaceGalleryHint =>
      'Touchez la médaille d\'une photo pour l\'afficher sur la page publique de cette épreuve. Tout le monde peut voir cette page, et vous pouvez retirer une photo à tout moment.';

  @override
  String get runPhotosRaceGalleryPrivate =>
      'Rendez cette course publique pour partager ses photos sur la page de l\'épreuve.';

  @override
  String runPhotosRaceGalleryError(String error) {
    return 'Impossible de mettre à jour la page de l\'épreuve : $error';
  }

  @override
  String get profileRequestToFollow => 'Demander à s\'abonner';

  @override
  String get profileRequested => 'Demande envoyée';

  @override
  String get profileRequestSent => 'Demande d\'abonnement envoyée';

  @override
  String get profileRequestWithdrawn => 'Demande d\'abonnement retirée';

  @override
  String get profilePrivateTitle => 'Ce profil est privé';

  @override
  String profilePrivateBody(String name) {
    return 'Abonnez-vous à $name pour voir ses courses et ses abonnements. Chaque demande doit être validée par cette personne.';
  }

  @override
  String get profilePrivateRequestedBody =>
      'Votre demande attend une validation. Vous verrez ses courses une fois acceptée.';

  @override
  String profileNotifFollowRequest(String name) {
    return '$name souhaite s\'abonner à vous';
  }

  @override
  String get prefsPrivateProfile => 'Profil privé';

  @override
  String get prefsPrivateProfileSubtitle =>
      'Seuls les abonnés que vous acceptez voient vos courses, activités et listes d\'abonnés. On peut toujours vous trouver par votre nom et demander à s\'abonner.';

  @override
  String get prefsPrivateProfileFailed =>
      'Impossible de modifier la confidentialité du profil.';

  @override
  String get followRequestsTitle => 'Demandes d\'abonnement';

  @override
  String get youFollowRequestsSubtitle =>
      'Les personnes qui demandent à suivre votre profil privé';

  @override
  String get followRequestsEmptyTitle => 'Aucune demande en attente';

  @override
  String get followRequestsEmptyBody =>
      'Quand quelqu\'un demande à s\'abonner à votre profil privé, la demande apparaît ici.';

  @override
  String get followRequestsApprove => 'Accepter';

  @override
  String get followRequestsDecline => 'Refuser';

  @override
  String followRequestsApproved(String name) {
    return '$name peut maintenant voir votre profil';
  }

  @override
  String get followRequestsDeclinedBanner => 'Demande refusée';

  @override
  String get followRequestsLoadError =>
      'Impossible de charger les demandes d\'abonnement.';

  @override
  String get followRequestsActionFailed =>
      'Impossible de mettre à jour la demande.';

  @override
  String get coachingAthleteMapsClippedNote =>
      'Les cartes omettent les zones que cet athlète masque avec ses zones de confidentialité.';

  @override
  String coachingAthleteRunMapLabel(String date) {
    return 'Carte de la course du $date, sans les zones de confidentialité de l\'athlète';
  }

  @override
  String get stravaClubsHeading => 'Vos clubs Strava';

  @override
  String get stravaClubsIntro =>
      'Les clubs dont vous faites partie sur Strava. Vous seul voyez cette liste.';

  @override
  String get stravaClubsEmpty =>
      'Vous ne faites partie d\'aucun club sur Strava.';

  @override
  String get stravaClubsLoadError => 'Impossible de charger vos clubs Strava.';

  @override
  String get stravaClubsReconnectText =>
      'Votre connexion Strava a expiré, vos clubs Strava ne peuvent donc pas s\'afficher.';

  @override
  String get stravaClubsReconnect => 'Reconnecter Strava';

  @override
  String get stravaClubsSetUp => 'Créer sur Threkir';

  @override
  String get stravaClubsLinkToMine => 'Lier à mon club';

  @override
  String get stravaClubsPickClubLabel => 'Lequel de vos clubs est-ce ?';

  @override
  String get stravaClubsAdminOnly =>
      'Seul un administrateur de ce club sur Strava peut le faire venir sur Threkir.';

  @override
  String stravaClubsViewOnThrekir(String name) {
    return 'Voir $name';
  }

  @override
  String get stravaClubsUnlink => 'Dissocier';

  @override
  String stravaClubsLinked(String name) {
    return 'Lié à $name.';
  }

  @override
  String get stravaClubsLinkedNew => 'Votre club est lié à son club Strava.';

  @override
  String stravaClubsUnlinked(String name) {
    return '$name a été dissocié de Strava.';
  }

  @override
  String get stravaClubsSetUpNote =>
      'Une fois créé, votre club sera lié à son club Strava.';

  @override
  String stravaClubsCreatedNotLinked(String reason) {
    return 'Votre club a été créé, mais il n\'est pas lié à Strava : $reason';
  }

  @override
  String get stravaClubsErrAdminRequired =>
      'D\'après Strava, vous n\'êtes pas administrateur de ce club, il ne peut donc pas être lié.';

  @override
  String get stravaClubsErrAlreadyLinked =>
      'Ce club Strava est déjà lié à un autre club sur Threkir.';

  @override
  String get stravaClubsErrNotClubAdmin =>
      'Seul le propriétaire ou un administrateur du club Threkir peut le lier.';

  @override
  String get stravaClubsErrReconnect =>
      'Reconnectez Strava dans les Réglages, puis réessayez.';

  @override
  String stravaClubsErrRateLimited(String wait) {
    return 'Strava limite les requêtes pour le moment. Réessayez dans $wait.';
  }

  @override
  String stravaClubsErrTooManyRequests(String wait) {
    return 'Trop de tentatives en peu de temps. Réessayez dans $wait.';
  }

  @override
  String get stravaClubsErrGeneric => 'Impossible de lier le club. Réessayez.';

  @override
  String get stravaClubsErrUnlink =>
      'Impossible de dissocier le club. Réessayez.';

  @override
  String get seasonPlanTitle => 'Planifier une saison';

  @override
  String get seasonPlanIntro =>
      'Indiquez les épreuves de votre saison. Chaque épreuve A a son propre plan, les plans s\'enchaînent avec de la récupération entre eux, et chaque épreuve B ou C rejoint le plan dans lequel elle tombe.';

  @override
  String get seasonPlanDescribeTitle => 'Décrivez votre saison';

  @override
  String get seasonPlanDescribeHint =>
      'Indiquez vos épreuves, leurs dates et distances, et celles qui comptent le plus. Les épreuves s\'affichent ci-dessous pour vérification ; rien n\'est planifié avant votre confirmation.';

  @override
  String get seasonPlanDescribePlaceholder =>
      'ex. Marathon de Richmond le 14 novembre, puis Two Oceans le 3 avril en préparation, et Comrades le 13 juin.';

  @override
  String get seasonPlanDescribeButton => 'Trouver mes épreuves';

  @override
  String get seasonPlanDescribeWorking => 'Lecture…';

  @override
  String get seasonPlanDescribeFound =>
      'Épreuves trouvées dans votre description. Vérifiez chacune avant de continuer.';

  @override
  String get seasonPlanErrorConsent =>
      'L\'assistant de saison nécessite l\'information sur l\'IA mise à jour. Vous pouvez quand même ajouter vos épreuves ci-dessous.';

  @override
  String get seasonPlanErrorDailyLimit =>
      'Vous avez utilisé vos requêtes IA du jour. Ajoutez vos épreuves vous-même ci-dessous, ou réessayez demain.';

  @override
  String get seasonPlanErrorNotUnderstood =>
      'Aucune épreuve n\'a été trouvée. Ajoutez-les vous-même ci-dessous.';

  @override
  String get seasonPlanErrorInvalid =>
      'Cette description n\'a pas pu être utilisée. Ajoutez vos épreuves vous-même ci-dessous.';

  @override
  String get seasonPlanErrorSignIn =>
      'Reconnectez-vous pour utiliser l\'assistant. Vous pouvez quand même ajouter vos épreuves ci-dessous.';

  @override
  String get seasonPlanErrorUnavailable =>
      'L\'assistant n\'est pas disponible pour le moment. Ajoutez vos épreuves vous-même ci-dessous.';

  @override
  String get seasonPlanRacesTitle => 'Vos épreuves';

  @override
  String get seasonPlanRacesHint =>
      'Les épreuves A sont les objectifs de la saison, chacune a son propre plan. Les épreuves B sont des épreuves de préparation courues à fond ; les épreuves C sont courues à l\'entraînement.';

  @override
  String get seasonPlanNoRaces =>
      'Aucune épreuve pour l\'instant. Décrivez votre saison ci-dessus ou ajoutez une épreuve.';

  @override
  String seasonPlanRaceLegend(int n) {
    return 'Épreuve $n';
  }

  @override
  String seasonPlanRemoveRace(int n) {
    return 'Retirer l\'épreuve $n';
  }

  @override
  String get seasonPlanRaceName => 'Nom';

  @override
  String get seasonPlanRaceDate => 'Date';

  @override
  String seasonPlanRaceDistance(String unit) {
    return 'Distance ($unit)';
  }

  @override
  String get seasonPlanRacePriority => 'Priorité';

  @override
  String get seasonPlanPriorityA => 'A — épreuve objectif';

  @override
  String get seasonPlanPriorityB => 'B — épreuve de préparation';

  @override
  String get seasonPlanPriorityC => 'C — épreuve d\'entraînement';

  @override
  String get seasonPlanRaceGoal => 'Temps visé (facultatif)';

  @override
  String get seasonPlanAddRace => 'Ajouter une épreuve';

  @override
  String get seasonPlanDaysPerWeek => 'Jours par semaine';

  @override
  String get seasonPlanDaysPerWeekHint =>
      'Le nombre de jours d\'entraînement par semaine, utilisé pour chaque plan de la saison.';

  @override
  String get seasonPlanPreviewButton =>
      'Confirmer les épreuves et voir les plans';

  @override
  String get seasonPlanPreviewTitle => 'Votre saison';

  @override
  String get seasonPlanRefusedEmpty => 'Ajoutez au moins une épreuve.';

  @override
  String seasonPlanRefusedInvalid(String races) {
    return 'Vérifiez ces épreuves : $races. Chacune doit avoir un nom de 80 caractères maximum, une date et une distance.';
  }

  @override
  String seasonPlanRefusedNotAhead(String races) {
    return 'Ces épreuves ont lieu aujourd\'hui ou sont passées : $races. Retirez-les ou changez la date.';
  }

  @override
  String get seasonPlanRefusedNoA =>
      'Marquez au moins une épreuve en A. Les plans de la saison sont construits pour les épreuves A.';

  @override
  String seasonPlanRefusedFirstTooSoon(String races) {
    return '$races a lieu dans moins de quatre semaines, trop tôt pour un plan. Passez-la en B ou C, ou visez une épreuve A plus tardive.';
  }

  @override
  String seasonPlanRefusedTooClose(String races) {
    return '$races sont trop proches pour une récupération et un plan d\'au moins quatre semaines entre elles. Passez l\'une d\'elles en B.';
  }

  @override
  String seasonPlanPreviewHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count plans',
      one: '$count plan',
    );
    return '$_temp0, construits par le générateur de l\'app. Vérifiez-les, puis créez-les.';
  }

  @override
  String seasonPlanPlanWindow(String range, int weeks) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other: '$weeks semaines',
      one: '$weeks semaine',
    );
    return '$range · $_temp0';
  }

  @override
  String seasonPlanPlanGoal(String distance, String date) {
    return 'Objectif : $distance le $date';
  }

  @override
  String seasonPlanPlanGoalTime(String time) {
    return 'temps visé $time';
  }

  @override
  String get seasonPlanPlanRaces => 'Épreuves de ce plan';

  @override
  String seasonPlanPlanRaceLine(
    String priority,
    String name,
    String distance,
    String date,
  ) {
    return '$priority · $name · $distance · $date';
  }

  @override
  String get seasonPlanPlanCreated => 'Créé';

  @override
  String seasonPlanRecoveryLine(String race, int days, String range) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours',
      one: '$days jour',
    );
    return 'Récupération après $race : $_temp0 sans plan ($range)';
  }

  @override
  String get seasonPlanUnplacedTitle => 'Dans aucun plan';

  @override
  String seasonPlanUnplacedBefore(String race, String date) {
    return '$race le $date a lieu avant le début du premier plan.';
  }

  @override
  String seasonPlanUnplacedBetween(String race, String date) {
    return '$race le $date tombe dans la récupération entre deux plans.';
  }

  @override
  String seasonPlanUnplacedAfter(String race, String date) {
    return '$race le $date a lieu après la dernière épreuve A.';
  }

  @override
  String seasonPlanUnplacedSameDay(String race, String date) {
    return '$race le $date tombe le même jour qu\'une autre épreuve de son plan.';
  }

  @override
  String get seasonPlanUnplacedHint =>
      'Ces épreuves ne seront pas ajoutées. Changez leur date ou leur priorité pour les inclure.';

  @override
  String get seasonPlanCreating => 'Création…';

  @override
  String get seasonPlanRetry => 'Créer les plans restants';

  @override
  String seasonPlanCreateButton(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Créer $count plans',
      one: 'Créer $count plan',
    );
    return '$_temp0';
  }

  @override
  String seasonPlanBlocked(String plan, String existing) {
    return '$plan chevaucherait votre plan $existing. Rien n\'a été créé. Terminez ou déplacez d\'abord ce plan.';
  }

  @override
  String seasonPlanFailedNone(String error) {
    return 'Aucun plan n\'a été créé : $error';
  }

  @override
  String seasonPlanFailedPartial(String created, String failed, String error) {
    return 'Créés : $created. Pas encore créés : $failed ($error).';
  }

  @override
  String get seasonPlanReviewDisclosure => 'Consulter l\'information sur l\'IA';

  @override
  String get seasonPlanRaceDatePick => 'Choisir le jour J';

  @override
  String get seasonPlanRaceGoalHint =>
      'h:mm:ss, ex. 3:45:00. Laissez vide pour aucun temps visé.';

  @override
  String seasonPlanRowInvalid(int n) {
    return 'L\'épreuve $n doit avoir un nom, une date, une distance, et soit aucun temps visé, soit un temps au format h:mm:ss.';
  }

  @override
  String get workoutMoveAction => 'Déplacer à un autre jour';

  @override
  String get workoutMoveHint =>
      'Choisissez un jour de cette semaine. Une séance déjà prévue ce jour-là prend le jour que celle-ci libère.';

  @override
  String workoutMoveSwapsWith(String kind) {
    return 'Échange avec $kind';
  }

  @override
  String workoutMoveError(String error) {
    return 'Impossible de déplacer cette séance : $error';
  }

  @override
  String get workoutMoveSaveFirst =>
      'Enregistrez ou annulez vos modifications avant de déplacer cette séance.';

  @override
  String workoutSummaryMin(int n) {
    return '$n min';
  }

  @override
  String workoutSummarySec(int n) {
    return '$n s';
  }

  @override
  String workoutSummaryMinSec(int m, int s) {
    return '$m min $s s';
  }

  @override
  String workoutSummaryIntervals(int count, String run, String walk) {
    return '$count × ($run de course / $walk de marche)';
  }

  @override
  String workoutSummaryContinuous(String run) {
    return '$run de course';
  }

  @override
  String workoutSummaryWarmup(String duration) {
    return '$duration d\'échauffement';
  }

  @override
  String workoutSummaryCooldown(String duration) {
    return '$duration de retour au calme';
  }

  @override
  String workoutSummaryWithBoth(String warmup, String main, String cooldown) {
    return '$warmup, $main, $cooldown';
  }

  @override
  String workoutSummaryWithWarmup(String warmup, String main) {
    return '$warmup, $main';
  }

  @override
  String workoutSummaryWithCooldown(String main, String cooldown) {
    return '$main, $cooldown';
  }

  @override
  String workoutSummaryAbout(String duration) {
    return 'environ $duration';
  }

  @override
  String workoutZoneNamed(String code, String name) {
    return 'Zone $code · $name';
  }

  @override
  String workoutZoneRaw(String code) {
    return 'Zone $code';
  }

  @override
  String get workoutEffortJog => 'footing';

  @override
  String get workoutEffortEasy => 'facile';

  @override
  String get workoutEffortWalk => 'marche';

  @override
  String get workoutTaglineWalkRun =>
      'Séance de marche-course. Alternez course et marche au chrono.';

  @override
  String get workoutMetricSession => 'Séance';

  @override
  String workoutStructRepeatsMain(int count, String distance) {
    return '$count× $distance';
  }

  @override
  String get workoutStructRecovery => 'Récupération';

  @override
  String workoutStructRecoveryDetail(String distance, String effort) {
    return '$distance ($effort)';
  }

  @override
  String workoutStructTotal(String value) {
    return 'Total : $value';
  }

  @override
  String get workoutStructAtEasy => '@ facile';

  @override
  String workoutStructAtPace(String pace) {
    return '@ $pace';
  }

  @override
  String workoutUnknownPace(String word) {
    return 'allure inconnue « $word »';
  }

  @override
  String get workoutOpenLength => 'sans distance ni durée fixe';

  @override
  String workoutWatchShortened(int shown, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total',
      one: '$total',
    );
    return 'Votre montre affiche les $shown premières étapes sur $_temp0. Votre téléphone les exécute toutes.';
  }

  @override
  String get workoutEditClearsSteps =>
      'L\'enregistrement efface les étapes de la séance, car elles ne correspondent plus.';

  @override
  String get workoutEditCutsSteps =>
      'L\'enregistrement retire des répétitions ou raccourcit la partie rapide de la séance, pour l\'adapter à la nouvelle distance. Augmenter de nouveau la distance ne rétablit pas ce qui a été retiré.';

  @override
  String gymPercentOfMax(String percent) {
    return '$percent % de votre maximum';
  }

  @override
  String get workoutTimelineLabel => 'Chronologie des segments de la séance';

  @override
  String get workoutFreeFormTitle => 'Course en libre';

  @override
  String get workoutFreeFormHint =>
      'Aucun segment à suivre — courez simplement la distance à l\'allure suggérée.';

  @override
  String get workoutTaglineStructured =>
      'Séance structurée — suivez chaque segment tel qu\'indiqué.';

  @override
  String get workoutTaglineEasy => 'Effort facile en libre. Courez au feeling.';

  @override
  String get workoutTaglineLong =>
      'Sortie longue en libre. Gardez des forces pour la seconde moitié.';

  @override
  String get workoutTaglineRest =>
      'Jour de repos. Bougez légèrement seulement si vous en avez envie.';

  @override
  String get workoutTaglineRace => 'Jour J. Faites confiance à l\'affûtage.';

  @override
  String get workoutTaglineFreeForm => 'Course en libre.';

  @override
  String get workoutKindShortEasy => 'EF';

  @override
  String get workoutKindShortLong => 'SL';

  @override
  String get workoutKindShortRecovery => 'Réc';

  @override
  String get workoutKindShortTempo => 'T';

  @override
  String get workoutKindShortInterval => 'Fr';

  @override
  String get workoutKindShortMarathonPace => 'AM';

  @override
  String get workoutKindShortWalkRun => 'M/C';

  @override
  String get workoutKindShortRace => 'Épr';

  @override
  String get workoutKindShortRest => 'Rep';

  @override
  String get planDetailAriaCompletedSuffix => ', terminée';

  @override
  String get planDetailAriaSkippedSuffix => ', ignorée';

  @override
  String get planDetailAriaMissedSuffix => ', manquée';

  @override
  String get planDetailAriaTodaySuffix => ', aujourd\'hui';

  @override
  String get planDetailNextUp => 'À venir';

  @override
  String get planDetailGoAndRunIt => 'Allez-y, courez !';

  @override
  String get planDetailRestDayTitle => 'Jour de repos';

  @override
  String get planDetailRestDayHint =>
      'Aucune séance prévue — récupérez et préparez demain.';

  @override
  String get planDetailTodayLabel => 'Aujourd\'hui';

  @override
  String get planDetailRaceDayTitle => 'Jour J';

  @override
  String get planDetailWorkoutCompletion => 'Progression des séances';

  @override
  String get planDetailFirstWeek => 'Première semaine';

  @override
  String planDetailAssignedBy(String name) {
    return 'Attribué par $name';
  }

  @override
  String get planDetailAssignedByCoach => 'Attribué par votre coach';

  @override
  String planDetailBuiltForRace(String race, String date) {
    return 'Conçu pour $race · $date';
  }

  @override
  String planDetailStartedFrom(String author) {
    return 'Commencé à partir du plan de $author';
  }

  @override
  String get planDetailStartedFromRunner =>
      'Commencé à partir du plan d\'un autre coureur';

  @override
  String planDetailWeekOfN(int week, int total) {
    return 'Semaine $week sur $total';
  }

  @override
  String get planDetailPausedChip => 'En pause';

  @override
  String planDetailWeekDoneCount(int done, int total) {
    return '$done / $total faites';
  }

  @override
  String planDetailEarlierWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count semaines précédentes',
      one: '$count semaine précédente',
    );
    return '$_temp0';
  }

  @override
  String get planDetailShowEarlierWeeks => 'Afficher les semaines précédentes';

  @override
  String get planDetailHideEarlierWeeks => 'Masquer les semaines précédentes';

  @override
  String get planDetailGoToThisWeek => 'Aller à cette semaine';

  @override
  String get planNewStartingPoint => 'D\'où partez-vous ?';

  @override
  String get planNewStartingPointNew => 'Je n\'ai jamais couru';

  @override
  String get planNewStartingPointNewHint =>
      'Un plan marche-course sur 2 ou 3 jours par semaine, qui vous amène à courir sans pause marchée.';

  @override
  String get planNewStartingPointBuilding =>
      'Je cours un peu et je veux progresser';

  @override
  String get planNewStartingPointBuildingHint =>
      'Pas d\'épreuve en vue : choisissez une distance à atteindre, sans temps objectif.';

  @override
  String get planNewStartingPointRace => 'Je prépare une épreuve';

  @override
  String get planNewStartingPointRaceHint =>
      'Une épreuve objectif, et un temps objectif si vous en avez un.';

  @override
  String get planNewStartDateHintWalkRun =>
      'La semaine 1 commence ici. Un plan marche-course peut démarrer n\'importe quel jour, y compris aujourd\'hui.';

  @override
  String get planNewDaysPerWeekHint =>
      'Combien de jours par semaine le plan place une course ; les autres sont des jours de repos. Choisissez le nombre que vous pouvez tenir chaque semaine, pas celui de votre meilleure semaine.';

  @override
  String get planNewDaysPerWeekWalkRunHint =>
      'Un plan marche-course prévoit un jour de repos après chaque séance, il compte donc 2 ou 3 jours par semaine.';

  @override
  String get planNewGoalRaceHint =>
      'Détermine la durée du plan en semaines et jusqu\'où montent les sorties longues. Choisissez la distance que vous préparez, pas une que vous avez déjà courue.';

  @override
  String get planNewGoalTimeHint =>
      'Définit les allures cibles. Laissez vide pour un plan basé uniquement sur le volume.';

  @override
  String get planNewOverrideHelp =>
      'Laissez vide pour la durée habituelle de votre épreuve objectif. Renseignez-la si vous remontez depuis une date d\'épreuve plus proche ou plus lointaine.';

  @override
  String get planNewNameHelp =>
      'Le nom sous lequel le plan apparaît dans votre liste de plans et en tête de chaque semaine. Sans effet sur le calendrier.';

  @override
  String get planNewRecent5kConfirmHint =>
      'Sans cette case cochée, vos allures sont calculées à partir de votre temps objectif plutôt que du temps ci-dessus.';

  @override
  String planNewGoalAheadOfRecent(String predicted) {
    return 'Votre objectif est plus rapide que ce que suggèrent vos dernières courses : elles indiquent environ $predicted sur cette distance. Les allures sont calculées à partir de l\'objectif ; s\'il est ambitieux, toutes les allures du plan le sont aussi. Un objectif plus lent, ou un 5 km récent que vous confirmez ci-dessous, les cale sur ce que vous pouvez courir aujourd\'hui.';
  }

  @override
  String get planNewReturnTitle => 'Reprise après une pause';

  @override
  String planNewReturnBody(int weeks, String pre, String cap) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other: '$weeks semaines',
      one: '$weeks semaine',
    );
    return 'Vous avez fait une pause d\'environ $_temp0. Avant cela, vous couriez en moyenne $pre par semaine : la semaine 1 ne demande donc pas plus de $cap, et chaque semaine ajoute au plus 10 % jusqu\'à ce que le plan rejoigne son propre programme. Les séances de vitesse de ces semaines deviennent des footings.';
  }

  @override
  String get planNewReturnEaseBack => 'Reprendre en douceur';

  @override
  String get planNewReturnWalkRun =>
      'Reprendre plutôt avec des intervalles marche-course';

  @override
  String planNewThinHistory(String opening) {
    return 'Vous avez couru moins de 3 des 4 dernières semaines, ce plan ne peut donc pas être comparé à votre entraînement récent. Si la semaine 1 ($opening) dépasse ce que vous courez en ce moment, moins de jours ou des intervalles marche-course offrent un départ plus doux.';
  }

  @override
  String get planNewThinHistoryWalkRun =>
      'Commencer avec des intervalles marche-course';

  @override
  String planNewStarterSummary(int weeks, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other: '$weeks semaines',
      one: '$weeks semaine',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours par semaine',
      one: '$days jour par semaine',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String planNewStarterSummaryTimed(int weeks, int days, int min, int max) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other: '$weeks semaines',
      one: '$weeks semaine',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours par semaine',
      one: '$days jour par semaine',
    );
    return '$_temp0 · $_temp1 · $min à $max min par séance';
  }

  @override
  String plansStarterStarts(String date) {
    return 'Commence le $date';
  }

  @override
  String get plansStarterStart => 'Commencer ce plan';

  @override
  String get planNewStartDateHint =>
      'La semaine 1 commence ici. Les semaines du plan vont du dimanche au samedi : seul un dimanche peut être choisi.';

  @override
  String get planNewStartDatePickerHelp => 'Choisissez un dimanche';

  @override
  String get planNewStartDatePickerHelpWalkRun =>
      'Choisissez n\'importe quel jour';

  @override
  String get planNewHoursLabel => 'Heures';

  @override
  String get planNewMinutesLabel => 'Minutes';

  @override
  String get planNewSecondsLabel => 'Secondes';

  @override
  String get planNewNameRequired => 'Donnez un nom au plan.';

  @override
  String get planNewReadyMadeTitle => 'Partir d\'un plan tout prêt';

  @override
  String get planNewReadyMadeBody =>
      'Un plan intégré, ou un plan publié par un club dont vous êtes membre. Vous pourrez le modifier ensuite.';

  @override
  String get planNewReadyMadeButton => 'Parcourir les plans tout prêts';

  @override
  String get planNewReadyMadeBuiltIn => 'Plans intégrés';

  @override
  String get planNewReadyMadeClubs => 'De vos clubs';

  @override
  String get planNewBuildOwn => 'Ou créez le vôtre';

  @override
  String planNewSummary(int weeks, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      weeks,
      locale: localeName,
      other: '$weeks semaines',
      one: '$weeks semaine',
    );
    return '$_temp0 · se termine le $date';
  }

  @override
  String rateLimitRotateCalendarLink(String wait) {
    return 'Vous créez de nouveaux liens de calendrier trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitRestartPlan(String wait) {
    return 'Vous recommencez des plans trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String get planCalendarFeedTitle => 'Calendrier du plan d\'entraînement';

  @override
  String get planCalendarFeedTileSubtitle =>
      'Les séances de votre plan dans Google Agenda, Apple Calendrier ou Outlook';

  @override
  String get planCalendarFeedDescription =>
      'Abonnez-vous depuis Google Agenda, Apple Calendrier ou Outlook pour voir les séances de votre plan actif en événements sur la journée. Elles suivent votre plan quand il change.';

  @override
  String get planCalendarFeedLoadFailed =>
      'Impossible de charger votre lien de calendrier.';

  @override
  String get planCalendarFeedRetry => 'Réessayer';

  @override
  String get planCalendarFeedCreate => 'Créer un lien de calendrier';

  @override
  String get planCalendarFeedCreateFailed =>
      'Impossible de créer un lien de calendrier. Réessayez.';

  @override
  String get planCalendarFeedRevokeFailed =>
      'Impossible de désactiver le lien de calendrier. Réessayez.';

  @override
  String get planCalendarFeedUrlLabel => 'Lien de calendrier';

  @override
  String get planCalendarFeedShownOnce =>
      'Copiez ce lien maintenant. Il n\'est affiché qu\'une fois ; si vous le perdez, créez-en un nouveau.';

  @override
  String get planCalendarFeedCopy => 'Copier le lien';

  @override
  String get planCalendarFeedCopied => 'Lien copié';

  @override
  String get planCalendarFeedSubscribe => 'Ouvrir dans l\'app de calendrier';

  @override
  String planCalendarFeedActiveSince(String date) {
    return 'Lien de calendrier créé : $date';
  }

  @override
  String planCalendarFeedLastRead(String date) {
    return 'Dernière lecture par un calendrier : $date';
  }

  @override
  String get planCalendarFeedNeverRead => 'Aucun calendrier ne l\'a encore lu.';

  @override
  String get planCalendarFeedLostLink =>
      'Le lien ne peut plus être affiché. Créez-en un nouveau si besoin ; l\'ancien cesse alors de fonctionner.';

  @override
  String get planCalendarFeedRotate => 'Créer un nouveau lien';

  @override
  String get planCalendarFeedRevoke => 'Désactiver';

  @override
  String get planCalendarFeedRotateTitle =>
      'Créer un nouveau lien de calendrier ?';

  @override
  String get planCalendarFeedRotateMessage =>
      'Le lien actuel cesse de fonctionner immédiatement. Un calendrier abonné ne se met plus à jour tant que vous ne vous réabonnez pas avec le nouveau lien.';

  @override
  String get planCalendarFeedRevokeTitle =>
      'Désactiver le lien de calendrier ?';

  @override
  String get planCalendarFeedRevokeMessage =>
      'Le lien cesse de fonctionner immédiatement et les calendriers abonnés ne se mettent plus à jour. Les événements déjà copiés peuvent rester jusqu\'à la prochaine actualisation du calendrier.';

  @override
  String get planCalendarFeedPrivacy =>
      'Toute personne disposant du lien voit les dates, types et objectifs de vos séances. Il ne contient ni lieu, ni notes, ni nom de plan. Créez un nouveau lien si vous l\'avez partagé par erreur.';

  @override
  String get commonStaleOffline =>
      'Vous êtes hors ligne. Affichage des dernières données chargées.';

  @override
  String get commonStaleRefreshFailed =>
      'Actualisation impossible. Affichage des dernières données chargées.';

  @override
  String get commonSavedOnPhone =>
      'Enregistré sur ce téléphone. La synchronisation se fera dès que vous serez de nouveau en ligne.';

  @override
  String get commonDeletedOnPhone =>
      'Supprimé sur ce téléphone. La synchronisation se fera dès que vous serez de nouveau en ligne.';

  @override
  String get pushTargetOpening => 'Ouverture…';

  @override
  String pushTargetOpenFailed(String error) {
    return 'Impossible d\'ouvrir cette notification : $error';
  }

  @override
  String get planDetailMoreActions => 'Autres actions du plan';

  @override
  String planDetailWeekActions(int n) {
    return 'Actions de la semaine $n';
  }

  @override
  String get planDetailShiftDates => 'Décaler les dates…';

  @override
  String get planDetailShiftTitle => 'Décaler tout le plan ?';

  @override
  String get planDetailShiftMessage =>
      'Toutes les séances et la date de votre épreuve seront décalées. Vous pouvez décaler à nouveau pour annuler.';

  @override
  String get planDetailShiftDaysLabel =>
      'Jours de décalage (négatif = plus tôt)';

  @override
  String get planDetailShiftDaysInvalid =>
      'Saisissez un nombre entier de jours entre -366 et 366, autre que 0.';

  @override
  String get planDetailShiftApply => 'Décaler les dates';

  @override
  String planDetailShiftDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Plan décalé de $n jours',
      one: 'Plan décalé de $n jour',
    );
    return '$_temp0';
  }

  @override
  String get planDetailShiftFollowingTitle =>
      'Décaler aussi les plans suivants ?';

  @override
  String planDetailShiftFollowingMessage(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Un décalage de $n jours empiète sur les plans prévus après celui-ci. Les décaler d\'autant conserve leur écart.',
      one:
          'Un décalage de $n jour empiète sur les plans prévus après celui-ci. Les décaler d\'autant conserve leur écart.',
    );
    return '$_temp0';
  }

  @override
  String get planDetailShiftFollowingApply => 'Les décaler aussi';

  @override
  String get planDetailShiftBlocked =>
      'Ces dates empiètent sur un plan qui précède celui-ci. Choisissez un décalage plus court ou terminez ce plan plus tôt.';

  @override
  String get planDetailMarkRecovery => 'Passer en semaine de récupération';

  @override
  String get planDetailRecoveryConfirmTitle =>
      'Passer cette semaine en récupération ?';

  @override
  String planDetailRecoveryConfirmMessage(int n) {
    return 'Le volume de la semaine $n passe à environ 60 % et les séances de qualité deviennent des footings. Les allures et distances d\'origine ne pourront pas être rétablies.';
  }

  @override
  String get planDetailRecoveryDone => 'Semaine passée en récupération';

  @override
  String get planDetailExportMarkdown => 'Exporter en Markdown';

  @override
  String get planDetailExportJson => 'Exporter en JSON';

  @override
  String get planDetailAbandonPlan => 'Abandonner le plan';

  @override
  String get planDetailDeletePlan => 'Supprimer le plan';

  @override
  String get planDetailEditDetails => 'Modifier les détails du plan';

  @override
  String get planDetailGoalTimeInvalid =>
      'Saisissez un temps objectif supérieur à zéro, minutes et secondes jusqu\'à 59.';

  @override
  String get planDetailGoalTimeRepaceHint =>
      'La modifier recalcule les allures cibles des séances à venir. Les séances passées, faites ou ignorées gardent les leurs, et un plan construit à partir d\'un 5 km récent garde ses allures.';

  @override
  String get planDetailNotesLabel => 'Notes';

  @override
  String get planDetailRulesLabel => 'Règles du plan, une par ligne';

  @override
  String get planDetailSaveDetails => 'Enregistrer';

  @override
  String get planDetailDetailsSaved => 'Plan mis à jour.';

  @override
  String planDetailDetailsSavedRepaced(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Plan mis à jour. Allures recalculées pour $n séances à venir.',
      one: 'Plan mis à jour. Allures recalculées pour $n séance à venir.',
    );
    return '$_temp0';
  }

  @override
  String get planDetailCycleAdjustCycle => 'Adapter à mon cycle';

  @override
  String get planDetailCycleAdjustPregnancy => 'Adapter à la grossesse';

  @override
  String get planDetailCycleAdjustConfirmTitle =>
      'Adapter les semaines restantes ?';

  @override
  String get planDetailCycleAdjustConfirmCycle =>
      'Les prochaines séances lors de vos jours de règles et de fin de phase lutéale seront allégées — une réduction modérée du volume, les séances de qualité courues à la sensation. Les séances passées ne changent pas.';

  @override
  String get planDetailCycleAdjustConfirmPregnancy =>
      'Les prochaines séances seront adaptées à la grossesse : les séances difficiles et les épreuves deviennent des footings faciles et le volume diminue par trimestre. Ce n\'est pas un avis médical — suivez les conseils de votre professionnel de santé. Les séances passées ne changent pas.';

  @override
  String get planDetailCycleAdjustDone => 'Semaines à venir adaptées.';

  @override
  String get planDetailCycleAdjustNone =>
      'Aucune séance à venir n\'avait besoin d\'être adaptée.';

  @override
  String get planDetailAdjustCycleDesc =>
      'Allège les prochaines séances pendant les jours de règles et de fin de phase lutéale de votre cycle. Les séances passées ne changent pas.';

  @override
  String get planDetailAdjustPregnancyDesc =>
      'Transforme les prochaines séances difficiles en footings faciles et réduit le volume par trimestre. Les séances passées ne changent pas.';

  @override
  String get planDetailResumeShiftTitle => 'Reprendre et décaler ?';

  @override
  String planDetailResumeShiftMessage(int n, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Ce plan redevient votre plan actif. Les semaines que vous n\'aviez pas commencées sont décalées de $n semaines, pour reprendre la semaine prochaine au lieu de les compter comme manquées. Il se termine désormais le $date.',
      one:
          'Ce plan redevient votre plan actif. Les semaines que vous n\'aviez pas commencées sont décalées de $n semaine, pour reprendre la semaine prochaine au lieu de les compter comme manquées. Il se termine désormais le $date.',
    );
    return '$_temp0';
  }

  @override
  String planDetailResumeShiftedDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Plan repris et décalé de $n semaines.',
      one: 'Plan repris et décalé de $n semaine.',
    );
    return '$_temp0';
  }

  @override
  String get planDetailRestartPlan => 'Recommencer le plan…';

  @override
  String get planDetailRestartTitle => 'Recommencer ce plan';

  @override
  String get planDetailRestartChangeDate => 'Changer la date de début';

  @override
  String planDetailRestartConfirmLive(String date, String end) {
    return 'La nouvelle copie commence le $date et se termine le $end. Ce plan, ainsi que tout plan actif que ces dates chevauchent, est classé comme abandonné. Ses semaines, séances et liens vers vos courses sont conservés.';
  }

  @override
  String planDetailRestartConfirmOver(String date, String end) {
    return 'La nouvelle copie commence le $date et se termine le $end. Tout plan actif que ces dates chevauchent est classé comme abandonné. Ce plan conserve ses semaines, séances et liens vers vos courses.';
  }

  @override
  String planDetailRestartRaceMoves(String date) {
    return 'Le jour J passe au $date.';
  }

  @override
  String planDetailRestartRaceAhead(String date) {
    return 'L\'épreuve de ce plan, le $date, est encore à venir. Recommencer déplacerait le jour J : changez plutôt la date de l\'épreuve ou commencez un nouveau plan.';
  }

  @override
  String get planDetailRestartRaceAheadError =>
      'Ce plan comporte une épreuve encore à venir, il ne peut donc pas être recommencé.';

  @override
  String get planDetailRestartBeforeTodayError =>
      'Cette date de début est antérieure à aujourd\'hui dans le fuseau horaire de votre compte. Choisissez une date plus tardive.';

  @override
  String get planDetailRestartConfirm => 'Recommencer le plan';

  @override
  String get planDetailRestartDone =>
      'Plan recommencé. Voici votre nouvelle copie.';

  @override
  String get dashboardPlanPausedBody =>
      'En pause. Reprenez-le pour continuer ; les semaines manquées sont décalées.';

  @override
  String get planDetailChangeRaceDate => 'Changer la date de l\'épreuve…';

  @override
  String get planDetailRaceDatePickerHelp => 'Nouvelle date de l\'épreuve';

  @override
  String get planDetailRaceDateConfirmTitle =>
      'Changer la date de l\'épreuve ?';

  @override
  String planDetailRaceDateConfirmLater(int n, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Votre épreuve passe au $date. $n semaines de développement sont ajoutées avant l\'affûtage, qui reste tel quel. Les semaines déjà commencées ne changent pas.',
      one:
          'Votre épreuve passe au $date. $n semaine de développement est ajoutée avant l\'affûtage, qui reste tel quel. Les semaines déjà commencées ne changent pas.',
    );
    return '$_temp0';
  }

  @override
  String planDetailRaceDateConfirmEarlier(int n, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Votre épreuve passe au $date. $n semaines de développement sont retirées, et l\'affûtage reste tel quel. Les semaines déjà commencées ne changent pas.',
      one:
          'Votre épreuve passe au $date. $n semaine de développement est retirée, et l\'affûtage reste tel quel. Les semaines déjà commencées ne changent pas.',
    );
    return '$_temp0';
  }

  @override
  String planDetailRaceDateConfirmSameWeek(String date) {
    return 'Votre épreuve passe au $date, dans la même semaine. Aucune semaine n\'est ajoutée ni retirée, et l\'affûtage reste tel quel.';
  }

  @override
  String get planDetailRaceDateApply => 'Changer la date de l\'épreuve';

  @override
  String planDetailRaceDateDone(String date) {
    return 'Date de l\'épreuve changée au $date';
  }

  @override
  String planDetailRaceDateTooSoon(String date, String earliest) {
    return 'Le $date est trop tôt pour garder votre affûtage, même en retirant le développement. La date de l\'épreuve la plus proche possible pour ce plan est le $earliest.';
  }

  @override
  String get planDetailRaceDatePast =>
      'Choisissez une date d\'épreuve postérieure à aujourd\'hui.';

  @override
  String get planDetailRaceDateInvalid => 'Cette date n\'est pas valide.';

  @override
  String get planDetailRaceDateUnchanged =>
      'Votre épreuve est déjà ce jour-là.';

  @override
  String get planDetailRaceDateNoRace =>
      'Ce plan n\'a pas d\'épreuve à venir à déplacer.';

  @override
  String get planDetailRaceDateWeekStarted =>
      'La semaine de l\'épreuve a commencé : aucune semaine ne peut plus être ajoutée avant. Choisissez un jour de cette semaine, ou créez un nouveau plan pour l\'épreuve plus tardive.';

  @override
  String get planDetailRaceDateTooFar =>
      'C\'est plus d\'un an plus tard. Créez plutôt un nouveau plan pour cette épreuve.';

  @override
  String get planDetailRaceDateNoBuild =>
      'Ce plan n\'a aucune semaine de développement à répéter, il ne peut donc pas être allongé.';

  @override
  String get planDetailRaceDateInTheWay =>
      'Une autre épreuve ou une séance terminée se trouve dans les semaines qui seraient déplacées. Modifiez-la d\'abord.';

  @override
  String get planDetailRaceDateOverlap =>
      'La nouvelle date de l\'épreuve empiète sur un autre plan actif. Déplacez ou terminez d\'abord ce plan.';

  @override
  String get phoneSurfaceVibrationCues => 'Signaux par vibration';

  @override
  String get phoneSurfaceVibrationCuesSubtitle =>
      'Vibre à chaque changement d\'étape de la séance, à la fin de la séance et lors des alertes d\'allure, même écran éteint. Un plan de séance vibre à chaque départ, repos, changement de côté et à la fin.';

  @override
  String get phoneSurfaceWidgetHeader => 'Aujourd\'hui';

  @override
  String get phoneSurfaceWidgetNoPlan => 'Aucun plan d\'entraînement';

  @override
  String get phoneSurfaceWidgetNoPlanAction => 'Choisir un plan';

  @override
  String get phoneSurfaceWidgetNothingScheduled => 'Rien de prévu';

  @override
  String get phoneSurfaceWidgetStale => 'Ouvrez Threkir pour actualiser';

  @override
  String get phoneSurfaceWidgetRestDay => 'Jour de repos';

  @override
  String get phoneSurfaceWidgetDone => 'Faite';

  @override
  String get phoneSurfaceWidgetSkipped => 'Ignorée';

  @override
  String get dashboardTrainForSomething => 'S\'entraîner pour un objectif';

  @override
  String get dashboardTrainForSomethingBody =>
      'Choisissez une épreuve ou une distance et obtenez un plan semaine par semaine avec des allures adaptées à votre forme.';

  @override
  String dashboardRecent5kTitle(String time, String date) {
    return 'Votre 5 km en $time le $date';
  }

  @override
  String get dashboardRecent5kBody =>
      'Créez un plan à partir de ce temps. Vous confirmerez qu\'il reflète toujours votre forme avant qu\'il ne fixe vos allures.';

  @override
  String get dashboardRecent5kCta => 'Créer un plan';

  @override
  String get dashboardRecent5kDismiss => 'Pas maintenant';

  @override
  String get dashboardRecent5kDismissFailed =>
      'Impossible d\'enregistrer ce choix : la suggestion pourrait réapparaître.';

  @override
  String get planNewRecent5kSuggested =>
      'Rempli à partir de votre 5 km récent. N\'activez l\'interrupteur ci-dessous que s\'il reflète votre forme actuelle.';

  @override
  String get planBreakTitle => 'Reprendre après une pause';

  @override
  String planBreakBody(int days, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours',
      one: '$days jour',
    );
    return 'Aucune course ni séance du plan enregistrée depuis le $date, soit $_temp0.';
  }

  @override
  String planBreakHintRace(String date) {
    return 'Vous pouvez reprendre le plan là où vous l\'avez laissé. Le jour J reste le $date et l\'affûtage est conservé ; chaque semaine refaite remplace une semaine de développement plus tardive.';
  }

  @override
  String get planBreakHintNoRace =>
      'Vous pouvez reprendre le plan là où vous l\'avez laissé ; la suite du plan est décalée pour faire de la place.';

  @override
  String get planBreakRepeat => 'Refaire cette semaine';

  @override
  String get planBreakWeeksLabel => 'Semaines';

  @override
  String get planBreakPushBack => 'Décaler le plan';

  @override
  String get planBreakShortenBuild => 'Raccourcir le développement';

  @override
  String get planBreakDismiss => 'Garder le plan tel quel';

  @override
  String get planBreakConfirmTitle => 'Modifier votre plan ?';

  @override
  String get planBreakConfirmApply => 'Modifier le plan';

  @override
  String planBreakPreviewRepeat(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Les $n dernières semaines sont refaites à partir de la semaine prochaine.',
      one: 'Cette semaine est refaite la semaine prochaine.',
      zero: 'Aucune semaine n\'est refaite.',
    );
    return '$_temp0';
  }

  @override
  String planBreakPreviewDropped(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n semaines de développement plus tardives sont retirées',
      one: '$n semaine de développement plus tardive est retirée',
    );
    return '$_temp0 pour faire de la place ; l\'affûtage ne change pas.';
  }

  @override
  String planBreakPreviewRaceDay(String date) {
    return 'Le jour J reste le $date.';
  }

  @override
  String planBreakPreviewEnd(String date) {
    return 'Les semaines suivantes sont décalées et le plan se termine désormais le $date.';
  }

  @override
  String get planBreakPreviewPast =>
      'Les semaines déjà courues et tout ce que vous avez fait ne changent pas.';

  @override
  String planBreakApplied(String date) {
    return 'Plan mis à jour. Il se termine le $date.';
  }

  @override
  String planBreakFailed(String error) {
    return 'Impossible de modifier le plan : $error';
  }

  @override
  String planBreakDismissFailed(String error) {
    return 'Impossible d\'enregistrer : $error';
  }

  @override
  String get planBreakUnavailable =>
      'Impossible de refaire autant de semaines dans ce plan.';

  @override
  String get planBreakWeeksFewer => 'Une semaine de moins';

  @override
  String get planBreakWeeksMore => 'Une semaine de plus';

  @override
  String get planAdjustTitle => 'Nous avons ajusté votre plan';

  @override
  String get planAdjustWhyMissedSession =>
      'Vous avez manqué une séance clé, alors nous l\'avons déplacée sur un jour facile.';

  @override
  String get planAdjustWhyMissedLongRun =>
      'Vous avez manqué une sortie longue, alors votre prochaine sortie longue est plus longue et vos footings sont plus courts.';

  @override
  String get planAdjustWhyMissedDays =>
      'Vous avez manqué plusieurs jours de suite, alors vos premières séances de reprise sont plus faciles.';

  @override
  String get planAdjustWhyPauseReturn =>
      'Vous revenez d\'une pause, alors votre première semaine de reprise est plus légère.';

  @override
  String planAdjustLineMoved(String workout, String fromDay, String toDay) {
    return '$workout : $fromDay → $toDay';
  }

  @override
  String planAdjustLineChanged(String day, String before, String after) {
    return '$day : $before → $after';
  }

  @override
  String planAdjustLineMovedAndChanged(
    String before,
    String fromDay,
    String after,
    String toDay,
  ) {
    return '$before, $fromDay → $after, $toDay';
  }

  @override
  String get planAdjustKeep => 'Garder la semaine d\'origine';

  @override
  String get planAdjustKept => 'Votre semaine d\'origine est de retour.';

  @override
  String planAdjustKeptSome(int restored, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'Rétablies : $restored sur $total courses.',
      one: 'Rétablies : $restored sur 1 course.',
    );
    return '$_temp0 Les autres sont faites, ignorées, modifiées ou passées.';
  }

  @override
  String get planAdjustKeptNone =>
      'Rien n\'a pu être rétabli. Ces courses sont faites, ignorées, modifiées ou passées.';

  @override
  String get planAdjustCoachTold =>
      'Votre coach est informé de ce changement et peut le voir.';

  @override
  String planAdjustState(String day, String workout) {
    return '$day · $workout';
  }

  @override
  String planAdjustKeepFailed(String error) {
    return 'Impossible de rétablir votre semaine d\'origine : $error';
  }

  @override
  String planAdjustFailed(String error) {
    return 'Impossible d\'ajuster votre plan : $error';
  }

  @override
  String planAdjustFreeLine(String before, String after, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Avec Pro, votre plan aurait changé $before en $after, et $count autres courses.',
      one:
          'Avec Pro, votre plan aurait changé $before en $after, et 1 autre course.',
      zero: 'Avec Pro, votre plan aurait changé $before en $after.',
    );
    return '$_temp0';
  }

  @override
  String missedPromptTitle(String kind, String day) {
    return 'Séance manquée : $kind le $day';
  }

  @override
  String missedPromptMakeUpBody(String from, String to) {
    return 'Rattrapez-la en allongeant votre prochaine sortie longue de $from à $to. Vous verrez la modification avant qu\'elle soit enregistrée.';
  }

  @override
  String get missedPromptCoveredBody =>
      'Votre prochaine sortie longue la couvre déjà, il n\'y a rien à ajouter.';

  @override
  String get missedPromptTaperBody =>
      'Vous êtes en affûtage, laissez tomber : garder de la fraîcheur pour le jour J compte plus qu\'une sortie longue de plus.';

  @override
  String get missedPromptRecoveryBody =>
      'Une semaine de récupération arrive, laissez tomber et laissez-la absorber l\'écart.';

  @override
  String get missedPromptLetGoBody =>
      'Seule une sortie longue vaut d\'être rattrapée. Laissez tomber celle-ci plutôt que de l\'entasser dans les jours qui viennent.';

  @override
  String get missedPromptMakeUp => 'Rattraper';

  @override
  String get missedPromptLetGo => 'Laisser tomber';

  @override
  String get missedPromptRecommended => 'Recommandé';

  @override
  String get missedPromptLetGoDone =>
      'C\'est noté. Votre plan continue tel quel.';

  @override
  String missedPromptSaveFailed(String error) {
    return 'Impossible d\'enregistrer votre réponse : $error';
  }

  @override
  String get missedPromptNothingToMakeUp => 'Il n\'y a plus rien à rattraper.';

  @override
  String get planDetailRepeatWeek => 'Refaire cette semaine';

  @override
  String get planDetailRepeatWeekOfferTitle => 'Trop dur ?';

  @override
  String get planDetailRepeatWeekOfferBody =>
      'Refaites cette semaine la semaine prochaine. Ce que vous avez fait reste fait, et le reste du plan recule d\'une semaine.';

  @override
  String planDetailRepeatWeekConfirmTitle(int n) {
    return 'Refaire la semaine $n ?';
  }

  @override
  String planDetailRepeatWeekConfirmMessage(
    int n,
    int copy,
    String start,
    String end,
  ) {
    return 'La semaine $n est refaite en semaine $copy, à partir du $start. Chaque semaine suivante recule d\'une semaine, et le plan se termine désormais le $end. Les séances faites restent telles quelles.';
  }

  @override
  String planDetailRepeatWeekConfirmRace(
    int n,
    int copy,
    String start,
    String race,
  ) {
    return 'La semaine $n est refaite en semaine $copy, à partir du $start. Pour garder l\'épreuve le $race, une semaine plus loin avant l\'affûtage est retirée. Les séances faites restent telles quelles.';
  }

  @override
  String get planDetailRepeatWeekAction => 'Refaire la semaine';

  @override
  String planDetailRepeatWeekDone(int n, String start) {
    return 'La semaine $n est refaite à partir du $start.';
  }

  @override
  String get planDetailRepeatWeekNoRoom =>
      'Il ne reste aucune semaine avant l\'affûtage pour faire de la place : refaire cette semaine déplacerait le jour J. Changez plutôt la date de l\'épreuve.';

  @override
  String get planDetailRepeatWeekInTheWay =>
      'Une semaine qui serait décalée contient une épreuve ou une séance déjà faite : cette semaine ne peut pas être refaite.';

  @override
  String get planDetailRepeatWeekLastWeek =>
      'C\'est la dernière semaine du plan : il n\'y a rien à décaler.';

  @override
  String get planDetailRepeatWeekNotNow =>
      'Seule cette semaine ou la précédente d\'un plan actif peut être refaite.';

  @override
  String rateLimitRepeatWeek(String wait) {
    return 'Vous répétez des semaines de plan trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitCreateOverlayLink(String wait) {
    return 'Vous créez de nouveaux liens d\'overlay trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String get planDetailRepeatWeekOverlap =>
      'Refaire cette semaine ferait empiéter le plan sur un autre plan actif. Déplacez ou terminez d\'abord ce plan.';

  @override
  String get missedPromptRepeatWeekBody =>
      'Manquer une séance ne vous coûte rien. Continuez, ou si cette semaine vous a semblé dure, refaites-la avant de passer à la suite. Répéter une semaine n\'a rien d\'un échec.';

  @override
  String get walkRunGraduationTitle => 'Vous l\'avez fait : du canapé aux 5 km';

  @override
  String get walkRunGraduationBodyFiveK =>
      'Vous avez couru 5 km sans vous arrêter. Vous avez commencé par une minute de course entre deux marches.';

  @override
  String get walkRunGraduationBodyFinished =>
      'Vous avez terminé le plan en courant tout du long, sans pause marchée. Vous avez commencé par une minute de course entre deux marches.';

  @override
  String get walkRunGraduationNextTitle => 'Et maintenant ?';

  @override
  String get walkRunGraduationTenK => 'Préparer un 10 km';

  @override
  String get walkRunGraduationKeepRunning =>
      'Ou gardez l\'habitude : trois courses faciles par semaine suffisent à conserver vos acquis, sans plan.';

  @override
  String planRecapTitle(String name) {
    return 'Le bilan de $name';
  }

  @override
  String get planRecapLoading => 'Chargement du bilan…';

  @override
  String get planRecapLoadFailed => 'Impossible de charger le bilan.';

  @override
  String get planRecapRetry => 'Réessayer';

  @override
  String get planRecapSessionsLabel => 'Séances';

  @override
  String planRecapSessionsValue(int done, int total) {
    return '$done sur $total';
  }

  @override
  String planRecapSessionsPct(int pct) {
    return '$pct % réalisé';
  }

  @override
  String planRecapSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ignorées',
      one: '$count ignorée',
    );
    return '$_temp0';
  }

  @override
  String planRecapMissed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count manquées',
      one: '$count manquée',
    );
    return '$_temp0';
  }

  @override
  String get planRecapLongRunsLabel => 'Sorties longues';

  @override
  String planRecapLongRunsRange(String first, String longest) {
    return 'De $first à $longest';
  }

  @override
  String planRecapLongRunsLongest(String longest) {
    return 'La plus longue : $longest';
  }

  @override
  String get planRecapDistanceLabel => 'Distance';

  @override
  String get planRecapTimeLabel => 'Temps';

  @override
  String planRecapVolumeValue(String done, String planned) {
    return '$done sur $planned';
  }

  @override
  String planRecapTimeValue(int h, int m) {
    return '$h h $m min';
  }

  @override
  String get planRecapRaceLabel => 'Jour J';

  @override
  String planRecapRaceRun(String time, String distance) {
    return '$time pour $distance';
  }

  @override
  String get planRecapRaceDnf => 'Abandon';

  @override
  String get planRecapRaceNoRun =>
      'Marquée comme faite, aucune course enregistrée liée';

  @override
  String get planRecapRaceNotRun => 'Aucune course enregistrée le jour J';

  @override
  String get planRecapRecordsLabel => 'Records personnels';

  @override
  String get planRecapRecordsNone =>
      'Aucun nouveau record personnel pendant ce plan.';

  @override
  String get planRecapBracketMile => 'Mile';

  @override
  String get planRecapBracket5k => '5 km';

  @override
  String get planRecapBracket8k => '8 km';

  @override
  String get planRecapBracket10k => '10 km';

  @override
  String get planRecapBracket12k => '12 km';

  @override
  String get planRecapBracketHalf => 'Semi-marathon';

  @override
  String get planRecapBracketMarathon => 'Marathon';

  @override
  String get planRecapNextTitle => 'Et maintenant';

  @override
  String planRecapRecovery(int days, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours faciles',
      one: '$days jour facile',
    );
    return 'Récupérez d\'abord : $_temp0, jusqu\'au $date.';
  }

  @override
  String planRecapNextPlan(String date) {
    return 'Votre prochain plan peut commencer le $date.';
  }

  @override
  String planRecapNextPlanSeeded(String date, String time) {
    return 'Votre prochain plan peut commencer le $date, avec des allures tirées d\'un 5 km en $time, l\'équivalent de votre épreuve. Vous le confirmez dans l\'assistant.';
  }

  @override
  String get planRecapNextPlanCta => 'Créer votre prochain plan';

  @override
  String get prefsExtraRecovery =>
      'Plus de récupération entre les jours difficiles';

  @override
  String get prefsExtraRecoveryHint =>
      'Les nouveaux plans laissent 72 heures entre votre sortie longue et la séance difficile suivante, et allègent une semaine sur trois au lieu d\'une sur quatre. Les plans le font déjà à partir de 50 ans si votre date de naissance est renseignée.';

  @override
  String get planNewExtraRecoveryHint =>
      'Espace davantage les séances difficiles et allège une semaine sur trois. Enregistré dans vos réglages d\'entraînement : chaque nouveau plan l\'utilise.';

  @override
  String get planNewExtraRecoverySaveFailed =>
      'Impossible d\'enregistrer ce réglage. Réessayez.';

  @override
  String get planNewMastersRecoveryApplied =>
      'Comme vous avez 50 ans ou plus, ce plan espace davantage les séances difficiles et allège une semaine sur trois.';

  @override
  String get planNewDobHintAbsent =>
      'Les plans donnent automatiquement plus de récupération aux coureurs de 50 ans et plus.';

  @override
  String get planNewDobHintAbsentAction => 'Ajouter votre date de naissance';

  @override
  String get planNewDobHintHealthData =>
      'Les plans ne peuvent utiliser votre date de naissance pour s\'adapter à votre âge qu\'avec votre consentement aux données de santé.';

  @override
  String get planNewDobHintHealthDataAction => 'Consulter le consentement';

  @override
  String planTrialTitle(String duration) {
    return 'Essayez Pro gratuitement pendant $duration';
  }

  @override
  String get planTrialBody =>
      'Avec Pro, votre plan s\'ajuste tout seul quand vous l\'ouvrez après avoir manqué une séance clé, une sortie longue ou plusieurs jours de suite.';

  @override
  String planTrialChargeAnnual(String price, String date) {
    return 'Vous payez $price le $date, puis chaque année jusqu\'à ce que vous résiliiez.';
  }

  @override
  String planTrialChargeMonthly(String price, String date) {
    return 'Vous payez $price le $date, puis chaque mois jusqu\'à ce que vous résiliiez.';
  }

  @override
  String get planTrialCancelIos =>
      'Pour résilier avant, ouvrez Réglages sur votre iPhone, touchez votre nom, puis Abonnements.';

  @override
  String get planTrialCancelAndroid =>
      'Pour résilier avant, ouvrez Google Play, touchez votre photo de profil, puis Paiements et abonnements.';

  @override
  String get planTrialStart => 'Commencer l\'essai gratuit';

  @override
  String get planTrialNotNow => 'Pas maintenant';

  @override
  String get planTrialCancelled =>
      'Rien n\'a été débité. Votre plan est enregistré.';

  @override
  String get planTrialFailed =>
      'L\'essai n\'a pas pu commencer. Votre plan est enregistré.';

  @override
  String get planTrialStarted =>
      'Pro est activé. Votre plan s\'ajuste désormais tout seul quand vous l\'ouvrez après avoir manqué une séance clé, une sortie longue ou plusieurs jours de suite.';

  @override
  String get planTrialDone => 'Voir mon plan';

  @override
  String get messagesAiTag => 'IA';

  @override
  String get messagesAiTagSr => 'Généré par l\'IA';

  @override
  String get messagesCoachRowIntro =>
      'Posez vos questions sur votre entraînement, votre plan ou une course.';

  @override
  String get messagesCoachPin => 'Épingler le Coach IA en haut';

  @override
  String get messagesCoachUnpin => 'Désépingler le Coach IA';

  @override
  String get messagesCoachPlacementFailed =>
      'Impossible d\'enregistrer l\'emplacement du Coach IA. Réessayez.';

  @override
  String get prefsSectionMessages => 'Messages';

  @override
  String get prefsCoachInMessages => 'Coach IA dans Messages';

  @override
  String get prefsReadReceipts => 'Confirmations de lecture';

  @override
  String get prefsReadReceiptsHint =>
      'Indique aux autres quand vous avez lu leurs messages. Si vous les désactivez, vous ne verrez pas non plus quand ils ont lu les vôtres.';

  @override
  String get prefsReadReceiptsFailed =>
      'Impossible de modifier les confirmations de lecture.';

  @override
  String get prefsCoachInMessagesPinned => 'Épinglé en haut';

  @override
  String get prefsCoachInMessagesListed => 'Avec vos conversations';

  @override
  String get prefsCoachInMessagesHidden => 'Masqué';

  @override
  String get prefsDisclosureLevel => 'Niveau de détail';

  @override
  String get prefsProgressCards => 'Cartes de la page Progression';

  @override
  String get prefsProgressCardsHint =>
      'Décochez un groupe pour le retirer de la page Progression. Ce choix vous suit sur tous vos appareils.';

  @override
  String get prefsDisclosureAuto => 'Automatique';

  @override
  String get prefsDisclosureSimple => 'L\'essentiel';

  @override
  String get prefsDisclosureStandard => 'L\'habituel';

  @override
  String get prefsDisclosureFull => 'Tout';

  @override
  String prefsDisclosureHint(String level) {
    return 'Ce que l\'app déplie avant que vous en demandiez plus. Automatique lit l\'objectif que vous avez défini et le nombre de courses enregistrées, et choisit $level aujourd\'hui. Rien n\'est jamais masqué définitivement : une section repliée n\'est qu\'à un toucher de s\'ouvrir.';
  }

  @override
  String get dashboardTrainingLoadSection => 'Charge d\'entraînement';

  @override
  String get dashboardTrainingLoadSectionHint =>
      'Vos chiffres de forme, de fatigue et de fraîcheur. Replié parce que vous avez demandé l\'essentiel : ouvrez-le quand vous voulez.';

  @override
  String get dashboardTrainingLoadSectionAction =>
      'Changer le niveau de détail';

  @override
  String recapCardKicker(String period) {
    return 'Mon $period en course';
  }

  @override
  String recapCardAcrossRuns(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'en $count courses',
      one: 'en 1 course',
    );
    return '$_temp0';
  }

  @override
  String recapCardStreakDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days jours',
      one: '1 jour',
    );
    return '$_temp0';
  }

  @override
  String get recapCardOnFoot => 'En mouvement';

  @override
  String get recapCardClimbed => 'Dénivelé';

  @override
  String get recapCardActiveMonths => 'Mois actifs';

  @override
  String get recapShareSheetTitle => 'Partager votre bilan';

  @override
  String get recapShareAspectSquare => 'Carré';

  @override
  String get recapShareAspectStory => 'Story';

  @override
  String get recapShareStyleVideo => 'Vidéo';

  @override
  String get recapShareVideoBody =>
      'Transformez ce bilan en courte vidéo verticale. Elle est créée dans votre navigateur sur threkir.com ; partagez-la ou enregistrez-la depuis là.';

  @override
  String get recapSharePreviewLabel => 'Aperçu de l\'image du bilan';

  @override
  String get recapShareImage => 'Partager l\'image';

  @override
  String get recapShareAsText => 'Partager en texte';

  @override
  String get recapShareImageError =>
      'Impossible de créer l\'image du bilan. Réessayez.';

  @override
  String get shareCardStyleVideo => 'Vidéo';

  @override
  String get shareCardVideoBody =>
      'Transformez cette course en vidéo verticale de survol 3D. Elle est créée dans votre navigateur sur threkir.com ; partagez-la ou enregistrez-la depuis là.';

  @override
  String get shareCardVideoOpen => 'Ouvrir l\'export vidéo';

  @override
  String get shareCardVideoError =>
      'Impossible d\'ouvrir le navigateur. Réessayez.';

  @override
  String get headToHeadCompare => 'Comparer avec un ami';

  @override
  String get headToHeadTitle => 'Face-à-face';

  @override
  String get headToHeadStyleVersus => 'Duel';

  @override
  String get headToHeadFriend => 'Ami';

  @override
  String get headToHeadLoading => 'Recherche d\'amis à comparer…';

  @override
  String get headToHeadEmpty =>
      'Personne avec qui comparer ici pour l\'instant. Il faut un ami que vous suivez et qui vous suit, avec un profil public, et une course publique ici de chacun de vous.';

  @override
  String get headToHeadLoadFailed => 'Impossible de charger la comparaison.';

  @override
  String get headToHeadRetry => 'Réessayer';

  @override
  String get headToHeadMe => 'Moi';

  @override
  String get headToHeadVs => 'vs';

  @override
  String headToHeadIWon(String margin) {
    return 'J\'ai gagné de $margin';
  }

  @override
  String headToHeadFriendWon(String name, String margin) {
    return '$name a gagné de $margin';
  }

  @override
  String get headToHeadTie => 'Égalité parfaite';

  @override
  String get headToHeadFriendFallback => 'Un ami';

  @override
  String get headToHeadPreview => 'Aperçu de la carte face-à-face';

  @override
  String get headToHeadPrivacy =>
      'Seuls les amis qui vous suivent en retour et ont un profil public peuvent être comparés, et uniquement sur des courses publiques.';

  @override
  String get streamerOverlayTitle => 'Overlay de streaming';

  @override
  String get streamerOverlayIntro =>
      'Ajoutez ce lien dans OBS ou votre app de streaming comme source navigateur. Il affiche vos données en direct sans rendre votre course publique.';

  @override
  String get streamerOverlayCreate => 'Créer le lien de l\'overlay';

  @override
  String get streamerOverlayCreated => 'Lien de l\'overlay prêt';

  @override
  String get streamerOverlayCreateFailed =>
      'Impossible de créer le lien de l\'overlay. Réessayez.';

  @override
  String get streamerOverlayUrlLabel => 'URL de la source navigateur';

  @override
  String get streamerOverlayCopy => 'Copier le lien';

  @override
  String get streamerOverlayCopied => 'Lien copié';

  @override
  String get streamerOverlayCopyFailed => 'Impossible de copier le lien.';

  @override
  String get streamerOverlayReplace => 'Remplacer le lien';

  @override
  String get streamerOverlayReplaceTitle => 'Remplacer le lien de l\'overlay ?';

  @override
  String get streamerOverlayReplaceMessage =>
      'L\'ancien lien cesse de fonctionner immédiatement. Mettez à jour la source navigateur dans votre app de streaming.';

  @override
  String get streamerOverlayRevoke => 'Désactiver l\'overlay';

  @override
  String get streamerOverlayRevokeTitle =>
      'Désactiver l\'overlay de streaming ?';

  @override
  String get streamerOverlayRevokeMessage =>
      'Le lien cesse de fonctionner immédiatement. Vous pourrez en créer un nouveau plus tard.';

  @override
  String get streamerOverlayRevoked => 'Overlay de streaming désactivé';

  @override
  String get streamerOverlayRevokeFailed =>
      'Impossible de désactiver l\'overlay. Réessayez.';

  @override
  String get streamerOverlayDelayLabel => 'Délai du stream';

  @override
  String get streamerOverlayDelayHelp =>
      'Les spectateurs voient vos données avec ce délai. Il est appliqué sur notre serveur, personne ne peut le contourner.';

  @override
  String get streamerOverlayDelayNone => 'Aucun délai';

  @override
  String streamerOverlayDelaySeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String streamerOverlayDelayMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get streamerOverlayDelaySaved => 'Délai enregistré';

  @override
  String get streamerOverlayDelayFailed =>
      'Impossible de modifier le délai. Réessayez.';

  @override
  String get streamerOverlayShowMap => 'Afficher la trace de la course';

  @override
  String get streamerOverlayShowMapHelp =>
      'Dessine le parcours jusqu\'ici, sans vos zones de confidentialité. Aucune tuile de carte n\'est chargée.';

  @override
  String get streamerOverlayShowHeartRate => 'Afficher la fréquence cardiaque';

  @override
  String get streamerOverlayShowHeartRateHelp =>
      'La fréquence cardiaque est une donnée de santé. Elle n\'est affichée que tant que votre consentement aux données de santé est actif.';

  @override
  String get streamerOverlayHeartRateNeedsConsent =>
      'La fréquence cardiaque est une donnée de santé. Activez le consentement aux données de santé pour l\'afficher.';

  @override
  String get streamerOverlayReviewConsent => 'Consulter le consentement';

  @override
  String get streamerOverlaySettingsSaved =>
      'Réglages de l\'overlay enregistrés';

  @override
  String get streamerOverlayLinkChanged =>
      'Enregistré. Le lien a changé : copiez-le à nouveau dans votre app de streaming.';

  @override
  String get streamerOverlaySaveFailed =>
      'Impossible d\'enregistrer les réglages de l\'overlay. Veuillez réessayer.';

  @override
  String get streamerOverlayLoadFailed =>
      'Impossible de charger votre overlay de streaming.';

  @override
  String get streamerOverlayRetry => 'Réessayer';

  @override
  String get streamerOverlayUnavailable =>
      'L\'overlay de streaming n\'est pas disponible pour le moment.';

  @override
  String get liveSpectatorHeartRate => 'Fréquence cardiaque';

  @override
  String get shareCardStylePr => 'Carte record';

  @override
  String get shareCardPrHeadline => 'Nouveau record personnel';

  @override
  String get shareCardPrHeld => 'Record personnel';

  @override
  String shareCardPrFaster(String time) {
    return '$time plus rapide';
  }

  @override
  String shareCardPrPrevious(String time) {
    return 'Record précédent $time';
  }

  @override
  String shareCardPrFirst(String distance) {
    return 'Premier $distance enregistré';
  }

  @override
  String get shareCardPrRecord => 'Record';

  @override
  String get shareCardPrHint =>
      'Vos records restent privés. Seule cette image est partagée.';

  @override
  String get shareCardKind => 'À la une';

  @override
  String get shareCardKindStats => 'Stats';

  @override
  String get shareCardKindSplits => 'Splits';

  @override
  String get shareCardKindPr => 'Record';

  @override
  String get shareCardKindStreak => 'Série';

  @override
  String get shareCardKindRace => 'Épreuve';

  @override
  String get shareCardKindBadge => 'Badge';

  @override
  String shareCardSplitsHeading(int count, String pace) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count splits',
      one: '$count split',
    );
    return '$_temp0 · moy. $pace';
  }

  @override
  String get shareCardStreakCaption => 'jours d\'affilée';

  @override
  String get shareCardRaceFinisher => 'Finisher';

  @override
  String get shareCardBadgeKicker => 'Badge obtenu';

  @override
  String get shareCardKindCourse => 'Parcours de parc';

  @override
  String get shareCardCourseKicker => 'Temps sur parcours de parc';

  @override
  String shareCardCourseMonthRank(String rank, String month) {
    return 'N° $rank en $month';
  }

  @override
  String shareCardCourseRanks(
    String monthRank,
    String month,
    String seasonRank,
    String season,
  ) {
    return 'N° $monthRank en $month · n° $seasonRank en $season';
  }

  @override
  String get runDetailSharePr => 'Partager la carte record';

  @override
  String get profileNotifPersonalRecord =>
      'Vous avez établi un nouveau record personnel';

  @override
  String get badgesMakePublic => 'Rendre public';

  @override
  String get badgesMakePrivate => 'Rendre privé';

  @override
  String get badgesPrivate => 'Privé';

  @override
  String get badgesShare => 'Partager le badge';

  @override
  String get badgesToggleError =>
      'Impossible de modifier la visibilité. Réessayez.';

  @override
  String badgesShareText(String badge, String url) {
    return 'J\'ai obtenu le badge « $badge » sur Threkir : $url';
  }

  @override
  String get badgesPrivateShareHint =>
      'Rendez ce badge public pour le partager.';

  @override
  String get sharesTitle => 'Vos partages';

  @override
  String get sharesTileSubtitle =>
      'Visites, inscriptions et participations venues de vos liens';

  @override
  String get sharesTagline =>
      'Les résultats de vos liens partagés sur les 90 derniers jours. Ce ne sont que des totaux : personne qui ouvre un lien n\'est identifié.';

  @override
  String get sharesLoadFailed => 'Impossible de charger vos partages.';

  @override
  String get sharesEmptyTitle => 'Rien de partagé pour l\'instant';

  @override
  String get sharesEmptyBody =>
      'Partagez un plan public, un défi, une séance, un entraînement ou votre profil, et ses chiffres s\'afficheront ici.';

  @override
  String get sharesKindPlan => 'Plan';

  @override
  String get sharesKindChallenge => 'Défi';

  @override
  String get sharesKindProfile => 'Profil';

  @override
  String get sharesKindSession => 'Séance';

  @override
  String get sharesKindWorkout => 'Entraînement';

  @override
  String get sharesYourProfile => 'Votre profil';

  @override
  String get sharesUntitled => 'Sans titre';

  @override
  String get sharesVisits => 'Visites';

  @override
  String get sharesSignups => 'Inscriptions';

  @override
  String get sharesStarts => 'Plans démarrés';

  @override
  String get sharesJoins => 'Participations au défi';

  @override
  String sharesViaYourLink(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count via votre lien',
      one: '$count via votre lien',
    );
    return '$_temp0';
  }

  @override
  String sharesBotVisits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Plus $count visites de robots, non comptées ci-dessus.',
      one: 'Plus $count visite d\'un robot, non comptée ci-dessus.',
    );
    return '$_temp0';
  }

  @override
  String get sharesFootnote =>
      'Une inscription est comptée quand quelqu\'un crée un compte depuis un lien que vous avez partagé. Vos propres visites ne sont pas comptées.';

  @override
  String get routeDetailLineLoadFailed =>
      'Impossible de charger le tracé de l\'itinéraire. Vérifiez votre connexion et réessayez.';

  @override
  String get routeDetailLineEmpty =>
      'Cet itinéraire n\'a aucun tracé à afficher.';

  @override
  String get routeDetailLineRetry => 'Réessayer';

  @override
  String get locationErrorPermissionDenied =>
      'La localisation est désactivée pour cette app. Activez-la dans les Réglages.';

  @override
  String get locationErrorServicesOff =>
      'La localisation est désactivée sur cet appareil. Activez-la, puis réessayez.';

  @override
  String get locationErrorNoFix =>
      'Pas encore de position. Réessayez dans un instant.';

  @override
  String get routesImportNoTrack =>
      'Échec de l\'import : ce fichier ne contient aucun itinéraire d\'au moins deux points.';

  @override
  String get manualDurationErrorInvalid =>
      'Utilisez uniquement des nombres entiers';

  @override
  String get manualDurationErrorMinutes =>
      'Les minutes doivent être comprises entre 0 et 59';

  @override
  String get manualDurationErrorSeconds =>
      'Les secondes doivent être comprises entre 0 et 59';

  @override
  String manualDurationErrorTooLong(int hours) {
    return 'Une course ne peut pas durer plus de $hours heures';
  }

  @override
  String get manualDurationSlowTitle => 'Vérifiez la durée';

  @override
  String get manualDurationSlowBody =>
      'C\'est bien plus lent que la marche pour cette distance. Un chiffre est-il dans la mauvaise case ?';

  @override
  String get manualDurationSlowSave => 'Enregistrer quand même';

  @override
  String get manualDurationSlowFix => 'Corriger';

  @override
  String get manualDurationImpossiblyFast =>
      'Personne n\'a jamais parcouru cette distance aussi vite. Vérifiez la distance et le temps.';

  @override
  String get addRunStartInFuture =>
      'L\'heure de départ ne peut pas être dans le futur';

  @override
  String runDetailBlockedDurationTooLong(int hours) {
    return 'Cette course dure plus de $hours heures, ce qu\'aucune course ne peut faire : le stockage cloud la refuse et réessayer ne fonctionnera jamais. Corrigez sa durée pour l\'envoyer.';
  }

  @override
  String ttsDriveAhead(String distance, String kind, String label) {
    return 'Dans $distance : $kind, $label.';
  }

  @override
  String ttsDriveAheadKind(String distance, String kind) {
    return 'Dans $distance : $kind.';
  }

  @override
  String ttsDriveAt(String kind, String label) {
    return 'Maintenant : $kind, $label.';
  }

  @override
  String ttsDriveAtKind(String kind) {
    return 'Maintenant : $kind.';
  }

  @override
  String ttsDrivePassed(String kind, String label) {
    return 'Vous venez de passer : $kind, $label.';
  }

  @override
  String ttsDrivePassedKind(String kind) {
    return 'Vous venez de passer : $kind.';
  }

  @override
  String ttsDriveServices(String services) {
    return 'Services : $services.';
  }

  @override
  String ttsDriveClimb(String distance, String grade) {
    return '$distance à environ $grade pour cent.';
  }

  @override
  String ttsDriveCutoffClock(String clock) {
    return 'Barrière horaire à $clock.';
  }

  @override
  String ttsDriveCutoffElapsed(String time) {
    return 'Barrière horaire $time après le départ.';
  }

  @override
  String get ttsDriveStarted => 'Notes de parcours activées.';

  @override
  String ttsDriveLegDone(String done, String next) {
    return 'Étape $done terminée. L\'étape $next est prête.';
  }

  @override
  String get ttsDriveFinished =>
      'Vous avez atteint l\'arrivée. Notes de parcours arrêtées.';

  @override
  String get ttsDriveAbandoned =>
      'Vous êtes hors du parcours depuis un moment, les notes de parcours sont donc arrêtées.';

  @override
  String get courseDriveTitle => 'Parcourir le tracé en voiture';

  @override
  String get courseDriveNoticeTitle => 'Avant de prendre la route';

  @override
  String get courseDriveNoticeBody =>
      'Utilisez cette fonction avec un passager ou un téléphone fixé, et n\'y touchez pas en conduisant. Respectez le code de la route et la signalisation. Les routes du parcours peuvent être fermées le jour J, et l\'itinéraire de l\'appli de cartes peut différer du parcours.';

  @override
  String get courseDriveNoticeAccept => 'J\'ai compris';

  @override
  String get courseDriveMapsApp => 'Ouvrir dans';

  @override
  String get courseDriveAppGoogle => 'Google Maps';

  @override
  String get courseDriveAppApple => 'Plans d\'Apple';

  @override
  String get courseDriveAppWaze => 'Waze';

  @override
  String get courseDriveToStart => 'Aller au départ';

  @override
  String get courseDriveLegsHeading => 'Étapes';

  @override
  String courseDriveLeg(String n, String from, String to) {
    return 'Étape $n : $from à $to';
  }

  @override
  String get courseDriveGuidanceOnly =>
      'L\'itinéraire de l\'appli de cartes n\'est qu\'indicatif. Les notes suivent le vrai parcours.';

  @override
  String get courseDriveChecking =>
      'Vérification des tronçons que l\'appli de cartes peut suivre…';

  @override
  String get courseDriveAllDrivable =>
      'L\'appli de cartes peut suivre tout le parcours.';

  @override
  String get courseDriveCheckFailed =>
      'Impossible de vérifier quels tronçons l\'appli de cartes peut suivre.';

  @override
  String get courseDriveUndrivableHeading =>
      'L\'appli de cartes ne peut pas suivre ces tronçons';

  @override
  String courseDriveStretch(String from, String to) {
    return '$from à $to';
  }

  @override
  String get courseDriveNotesHeading => 'Notes du parcours';

  @override
  String get courseDriveNoNotes => 'Ce parcours n\'a aucun repère à lire.';

  @override
  String get courseDriveStart => 'Lancer les notes vocales';

  @override
  String get courseDriveStop => 'Arrêter';

  @override
  String get courseDriveWaiting =>
      'Rendez-vous sur le parcours. Les notes commencent quand vous l\'atteignez.';

  @override
  String courseDriveNextIn(String distance) {
    return 'Prochaine note dans $distance';
  }

  @override
  String get courseDriveNoMoreNotes => 'Plus aucune note à venir.';

  @override
  String get courseDriveFinished => 'Vous avez atteint l\'arrivée.';

  @override
  String get courseDriveAbandoned =>
      'Arrêté : vous étiez hors du parcours depuis 10 minutes.';

  @override
  String get courseDriveLocationDenied =>
      'La localisation est désactivée, les notes ne peuvent donc pas vous suivre.';

  @override
  String get courseDriveLoadFailed => 'Impossible de charger ce parcours.';

  @override
  String get courseDriveOpenFailed =>
      'Impossible d\'ouvrir l\'appli de cartes.';

  @override
  String courseDriveCutoffClock(String clock) {
    return 'Barrière horaire à $clock';
  }

  @override
  String courseDriveCutoffElapsed(String time) {
    return 'Barrière horaire $time après le départ';
  }

  @override
  String courseDriveClimb(String distance, String grade) {
    return '$distance à environ $grade %';
  }

  @override
  String get parksTitle => 'Parcours des parcs';

  @override
  String get parksLoading => 'Chargement des parcours…';

  @override
  String get parksLoadFailed => 'Impossible de charger les parcours.';

  @override
  String parksSavedCopy(String date) {
    return 'Copie enregistrée le $date. Pas de connexion, elle n\'est peut-être plus à jour.';
  }

  @override
  String get parksSavedCopyRefresh => 'Actualiser';

  @override
  String get parksSavedCopyStillOffline =>
      'Toujours pas de connexion. La copie enregistrée reste affichée.';

  @override
  String get parksRetry => 'Réessayer';

  @override
  String get parksEmpty =>
      'Aucun parcours pour l\'instant. Les premiers arrivent bientôt.';

  @override
  String get parksSearchPlaceholder => 'Rechercher des parcs et parcours…';

  @override
  String parksNoMatch(String query) {
    return 'Aucun parc ni parcours ne correspond à « $query »';
  }

  @override
  String parksCourseCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n parcours',
      one: '$n parcours',
    );
    return '$_temp0';
  }

  @override
  String get parksParkNotFoundTitle => 'Parc introuvable';

  @override
  String get parksParkNotFoundBody =>
      'Ce parc n\'est pas, ou plus, répertorié.';

  @override
  String get parksCourseNotFoundTitle => 'Parcours introuvable';

  @override
  String get parksCourseNotFoundBody =>
      'Ce parcours n\'est pas, ou plus, répertorié.';

  @override
  String get parksWebsite => 'Site web';

  @override
  String get parksWebsiteHint => 'Le site du parc, dans votre navigateur';

  @override
  String get parksNoCourses =>
      'Aucun parcours répertorié dans ce parc pour l\'instant.';

  @override
  String get parksAgencyNps => 'National Park Service';

  @override
  String get parksAgencyState => 'Parc d\'État';

  @override
  String get parksAgencyCounty => 'Parc de comté';

  @override
  String get parksAgencyUsfs => 'Forêt nationale';

  @override
  String get parksAgencyUsfws => 'Refuge faunique';

  @override
  String get parksAgencyOther => 'Parc';

  @override
  String get parksKindTrail => 'Sentier';

  @override
  String get parksShapeLoop => 'Boucle';

  @override
  String get parksShapeOutAndBack => 'Aller-retour';

  @override
  String get parksShapePointToPoint => 'Point à point';

  @override
  String get parksStatusOpen => 'Ouvert';

  @override
  String get parksStatusClosed => 'Fermé';

  @override
  String get parksStatusSeasonal => 'Saisonnier';

  @override
  String get parksClosedBanner =>
      'Ce parcours est fermé. Ses temps et classements restent, mais ne le courez pas avant sa réouverture.';

  @override
  String parksClosureSource(String name) {
    return 'Source : $name';
  }

  @override
  String parksSeasonReopens(String date) {
    return 'Fermeture saisonnière. Réouverture le $date.';
  }

  @override
  String parksStatusChecked(String date) {
    return 'État vérifié le $date';
  }

  @override
  String get parksDifficultyEasy => 'Facile';

  @override
  String get parksDifficultyModerate => 'Modéré';

  @override
  String get parksDifficultyHard => 'Difficile';

  @override
  String get parksStatDistance => 'Distance';

  @override
  String get parksStatElevation => 'Dénivelé positif';

  @override
  String get parksStatShape => 'Forme';

  @override
  String get parksStatLaps => 'Tours';

  @override
  String get parksPreviewHint =>
      'Choisissez un parcours pour voir son tracé et où il commence.';

  @override
  String get parksMapWholeCourse => 'Tout le parcours';

  @override
  String get parksOpenCourse => 'Ouvrir le parcours';

  @override
  String get parksPreviewClose => 'Fermer l\'aperçu';

  @override
  String get parksNoTimesYet =>
      'Aucun temps ici cette saison pour l\'instant. Le vôtre pourrait être le premier.';

  @override
  String get parksStatSurface => 'Revêtement';

  @override
  String get parksStatDifficulty => 'Difficulté';

  @override
  String parksBoardCardMine(String rank, String time) {
    return 'Vous êtes n° $rank cette année · $time';
  }

  @override
  String parksBoardMyPlace(String rank, String time) {
    return 'Vous êtes n° $rank · $time';
  }

  @override
  String parksBoardCardFastest(String time) {
    return 'Meilleur temps cette année : $time';
  }

  @override
  String get parksBoardCardNone =>
      'Aucun temps cette année pour l\'instant. Courez le parcours et le vôtre sera le premier.';

  @override
  String get parksBoardCardOpen =>
      'Découvrez qui est le plus rapide sur ce parcours.';

  @override
  String get parksBoardKindLabel => 'Classement';

  @override
  String get parksBoardSeasonLabel => 'Saison';

  @override
  String get parksBoardFastest => 'Plus rapides';

  @override
  String get parksBoardCompletions => 'Le plus de passages';

  @override
  String get parksPeriodThisMonth => 'Ce mois-ci';

  @override
  String parksSeasonThisYear(int year) {
    return 'Cette année ($year)';
  }

  @override
  String get parksSeasonAllTime => 'Depuis toujours';

  @override
  String get parksPeriodPrevMonth => 'Mois précédent';

  @override
  String get parksPeriodNextMonth => 'Mois suivant';

  @override
  String parksCompletionDays(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n jours',
      one: '$n jour',
    );
    return '$_temp0';
  }

  @override
  String parksMonthRunners(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n coureurs ce mois-ci',
      one: '$n coureur ce mois-ci',
    );
    return '$_temp0';
  }

  @override
  String get parksMonthRunnersFailed =>
      'Impossible de charger le nombre de coureurs de chaque parcours ce mois-ci.';

  @override
  String get parksNoEfforts =>
      'Aucun temps dans ce classement pour l\'instant. Courez le parcours et le vôtre sera le premier.';

  @override
  String parksBoardStatus(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n coureurs dans ce classement.',
      one: '$n coureur dans ce classement.',
      zero: 'Pas encore de temps dans ce classement.',
    );
    return '$_temp0';
  }

  @override
  String get parksSignInForBoards =>
      'Connectez-vous pour voir les classements de ce parcours.';

  @override
  String get parksSignIn => 'Se connecter';

  @override
  String get parksBoardFailed => 'Impossible de charger ce classement.';

  @override
  String get parksSafetyNotice =>
      'Suivez le tracé du parcours sur la carte et passez par chaque point de contrôle dans l\'ordre, sinon votre temps ne compte pas.';

  @override
  String get parksNoticeParkHours => 'Terminez avant la fermeture du parc.';

  @override
  String get parksNoticeFord =>
      'Le parcours traverse un ruisseau sans pont. Après la pluie, il peut être trop profond pour passer.';

  @override
  String get parksNoticePavedTrail =>
      'Partagé avec les cyclistes. Tenez votre droite et emportez de l\'eau : il peut y avoir peu de fontaines.';

  @override
  String get parksNoticeLongTrail =>
      'Parcours long : emportez de l\'eau et de quoi manger.';

  @override
  String get parksNoticeParkHoursLong =>
      'Parcours long : partez assez tôt pour terminer avant la fermeture du parc.';

  @override
  String get parksSurfacePaved => 'Revêtu';

  @override
  String get parksNoticeOpenTrail =>
      'Un contre-la-montre sur des sentiers ouverts à tous, pas une compétition. Personne ne l\'encadre.';

  @override
  String get parksNotAffiliated =>
      'Threkir publie ces parcours. Ils ne sont ni organisés, ni parrainés, ni approuvés par le parc ou l\'organisme qui le gère. Les règles, horaires, droits d\'entrée et fermetures du parc s\'appliquent.';

  @override
  String get parksTimesNotEventResults =>
      'Les temps affichés ici sont des temps Threkir sur ces chemins. Ce ne sont les résultats d\'aucun événement qui s\'y déroule.';

  @override
  String get parksSharedUseSaturdayMorningGroup =>
      'Des groupes organisés empruntent ces chemins le samedi matin. Cédez-leur le passage et évitez de chronométrer un effort au milieu d\'eux.';

  @override
  String get parksGroupPermitNotice =>
      'Les règles du parc s\'appliquent. Une sortie en groupe ou un événement ici peut nécessiter une autorisation du parc. Renseignez-vous auprès de lui avant de venir.';

  @override
  String get parksAttributionOsm =>
      'Tracé du parcours © contributeurs d\'OpenStreetMap';

  @override
  String get parksAttributionNps =>
      'Tracé du parcours issu des données de sentiers du National Park Service';

  @override
  String get parksAttributionAgency =>
      'Tracé du parcours issu des données de sentiers du parc';

  @override
  String get parksAttributionTraced =>
      'Tracé du parcours relevé sur la carte publiée du parc';

  @override
  String get parksRunThisCourse => 'Courir ce parcours';

  @override
  String get parksRunThisCourseFailed =>
      'Impossible de charger ce parcours. Vérifiez votre connexion et réessayez.';

  @override
  String get parksRunThisCourseRecording =>
      'Terminez d\'abord la course en cours d\'enregistrement, puis chargez ce parcours.';

  @override
  String get parksShareGpx => 'Partager le GPX';

  @override
  String get parksBrowseLink => 'Parcours des parcs';

  @override
  String get parksBrowseLinkDescription =>
      'Des parcours à courir quand vous voulez';

  @override
  String parksCourseLaps(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n tours',
      one: '$n tour',
    );
    return '$_temp0';
  }

  @override
  String parksCourseClimb(String elevation) {
    return '$elevation D+';
  }

  @override
  String get parksWebsiteOpenFailed => 'Impossible d\'ouvrir le site du parc.';

  @override
  String get parksElevationProfile => 'Profil d\'altitude';

  @override
  String get parksBoardEmptyTitle =>
      'Aucun temps pour l\'instant. Courez-le avec Threkir et le vôtre apparaîtra ici.';

  @override
  String get parksLegendTitle => 'Légende de la carte';

  @override
  String get parksLegendStart => 'Départ';

  @override
  String get parksLegendFinish => 'Arrivée';

  @override
  String get parksLegendStartFinish => 'Départ et arrivée';

  @override
  String get parksMapJumpStart => 'Afficher le départ sur la carte';

  @override
  String get parksMapJumpFinish => 'Afficher l\'arrivée sur la carte';

  @override
  String get parksMapJumpStartFinish =>
      'Afficher le départ et l\'arrivée sur la carte';

  @override
  String get parksMapJumpWholeCourse => 'Afficher le parcours entier';

  @override
  String get parksMapLookAround => 'Explorer la carte';

  @override
  String get parksCourseLoadFailed => 'Impossible de charger ce parcours.';

  @override
  String get parksEndsCopy => 'Copier';

  @override
  String get parksEndsCopyStart => 'Copier les coordonnées du départ';

  @override
  String get parksEndsCopyFinish => 'Copier les coordonnées de l\'arrivée';

  @override
  String get parksEndsCopyStartFinish =>
      'Copier les coordonnées du départ et de l\'arrivée';

  @override
  String get parksEndsCopied => 'Coordonnées copiées';

  @override
  String get parksEndsCopyFailed =>
      'Impossible de copier les coordonnées. Sélectionnez-les et copiez-les vous-même.';

  @override
  String get parksEndsDirections => 'Itinéraire';

  @override
  String get parksEndsDirectionsStart => 'Itinéraire vers le départ';

  @override
  String get parksEndsDirectionsFinish => 'Itinéraire vers l\'arrivée';

  @override
  String get parksLegendCheckpoints =>
      'Point de contrôle : votre course doit y passer';

  @override
  String get parksLegendDirection => 'Sens de course';

  @override
  String parksBoxesApart(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Lancez l\'enregistrement dans la zone verte. Suivez les flèches sur $n tours de la boucle et terminez dans la zone rouge.',
      one:
          'Lancez l\'enregistrement dans la zone verte. Suivez les flèches jusqu\'à la zone rouge.',
    );
    return '$_temp0';
  }

  @override
  String parksBoxesShared(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Lancez l\'enregistrement dans la zone de départ. Suivez les flèches sur $n tours de la boucle et terminez dans cette même zone.',
      one:
          'Lancez l\'enregistrement dans la zone de départ. Suivez les flèches et terminez dans cette même zone.',
    );
    return '$_temp0';
  }

  @override
  String get parksEndsGetDirections => 'Itinéraire jusqu\'au départ';

  @override
  String get parksTurnAround => 'Demi-tour';

  @override
  String get parksLegendTurnAround =>
      'Demi-tour ici : votre course doit y passer';

  @override
  String get parksBoxesOutAndBack =>
      'Lancez l\'enregistrement dans la zone de départ. Suivez les flèches jusqu\'au repère Demi-tour, puis revenez à la zone.';

  @override
  String parksMapCourseLabel(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Carte du parcours avec $n points de contrôle. La légende ci-dessous explique chaque repère.',
      one:
          'Carte du parcours avec $n point de contrôle. La légende ci-dessous explique chaque repère.',
      zero: 'Carte du parcours. La légende ci-dessous explique chaque repère.',
    );
    return '$_temp0';
  }

  @override
  String parksMapParkLabel(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Carte des $n parcours du parc',
      one: 'Carte du parcours du parc',
      zero: 'Carte du parc, sans parcours',
    );
    return '$_temp0';
  }

  @override
  String get parksMapLabel => 'Carte des parcours des parcs';

  @override
  String get parksAboutPark => 'À propos de ce parc';

  @override
  String get parksStartHere => 'Départ ici';

  @override
  String get parksCourseDetails => 'Détails du parcours';

  @override
  String get eventCourseLinesMapBoth =>
      'Carte des lignes de départ et d\'arrivée du parcours';

  @override
  String get eventCourseLinesMapStart =>
      'Carte de la ligne de départ du parcours';

  @override
  String get eventCourseLinesMapFinish =>
      'Carte de la ligne d\'arrivée du parcours';

  @override
  String get eventRacePreflightTitle => 'Vérifiez les parcours avant d\'armer';

  @override
  String get eventRacePreflightBlockedTitle =>
      'Cette course ne peut pas encore être armée';

  @override
  String get eventRacePreflightFixOnWeb =>
      'Les lignes du parcours se modifient dans l\'éditeur d\'événement sur le web.';

  @override
  String get eventRaceArmAnyway => 'Armer quand même';

  @override
  String get eventRacePreflightOk => 'OK';

  @override
  String eventRacePreflightNoFinish(String course) {
    return '$course : ni ligne ni point d\'arrivée, les coureurs terminent donc à la main.';
  }

  @override
  String eventRacePreflightNoStart(String course) {
    return '$course : pas de ligne de départ. Une course en chrono libre en a besoin.';
  }

  @override
  String eventRacePreflightSelfCross(String course) {
    return '$course : l\'itinéraire croise sa propre ligne d\'arrivée avant la fin, une arrivée par la ligne pourrait donc venir trop tôt.';
  }

  @override
  String eventRacePreflightFarStart(String course) {
    return '$course : la ligne de départ est à plus de 100 m de l\'itinéraire.';
  }

  @override
  String eventRacePreflightFarFinish(String course) {
    return '$course : la ligne d\'arrivée est à plus de 100 m de l\'itinéraire.';
  }

  @override
  String get runRaceScheduled => 'Départ programmé';

  @override
  String runRaceStartsIn(String label, String time) {
    return '$label commence dans $time';
  }

  @override
  String get runRaceSelfTimed => 'Chrono libre';

  @override
  String get runRaceSelfTimedSoon => 'Fenêtre en chrono libre';

  @override
  String runRaceSelfTimedHow(String label, String time) {
    return '$label : touchez « Cette course est ma tentative », puis Démarrer, et franchissez la ligne de départ. Ouverte jusqu\'à $time.';
  }

  @override
  String runRaceSelfTimedOpens(String label, String time) {
    return '$label ouvre à $time';
  }

  @override
  String runRaceToStartLine(String distance) {
    return '$distance jusqu\'à la ligne de départ';
  }

  @override
  String get runRaceStartCrossed => 'Ligne de départ franchie, chrono lancé';

  @override
  String get runRaceUndoResume => 'Pas terminé ? Reprendre';

  @override
  String get runRaceFinishUndone =>
      'Arrivée annulée. Quand vous aurez terminé, touchez « Arrêter », puis « Terminer la course ».';

  @override
  String get runRaceThisIsMyAttempt => 'Cette course est ma tentative';

  @override
  String get runRaceAttemptReady => 'Tentative prête : touchez Démarrer';

  @override
  String get eventRaceArmEarly => 'Armer plus tôt';

  @override
  String get eventRaceScheduledNotYet =>
      'Démarre seule à l\'heure prévue. Armez plus tôt pour vérifier les lignes dès maintenant.';

  @override
  String get eventRaceSelfTimedNotYet =>
      'S\'ouvre seule. Armez plus tôt pour vérifier les lignes dès maintenant.';

  @override
  String eventRaceGoAt(String time) {
    return 'Départ à $time';
  }

  @override
  String eventRaceOpensAt(String time) {
    return 'Ouvre à $time';
  }

  @override
  String eventRaceOpenUntil(String time) {
    return 'Ouverte jusqu\'à $time';
  }

  @override
  String eventRaceAutoEnds(String time) {
    return 'Se termine seule à $time';
  }

  @override
  String get eventRaceDelay => 'Retarder le départ';

  @override
  String eventRaceDelayBy(String minutes) {
    return '+$minutes min';
  }

  @override
  String get eventRaceExtend => 'Prolonger la fenêtre';

  @override
  String eventRaceExtendBy(String hours) {
    return '+$hours h';
  }

  @override
  String get eventRaceEndEarly => 'Fermer la fenêtre maintenant';

  @override
  String get eventRaceJoinAttempt => 'Participer et tenter';

  @override
  String eventRaceSelfTimedParticipant(String time) {
    return 'Course en chrono libre ouverte jusqu\'à $time. Participez, puis chronométrez votre tentative depuis l\'écran de course.';
  }

  @override
  String get profileNotifRaceStartingSoon =>
      'Une course à laquelle vous participez commence dans environ 10 minutes';

  @override
  String profileNotifRaceStartingSoonTitled(String title) {
    return '« $title » commence dans environ 10 minutes';
  }

  @override
  String get profileNotifRaceStartMoved =>
      'Le départ d\'une course à laquelle vous participez a été déplacé';

  @override
  String profileNotifRaceStartMovedTitled(String title) {
    return 'Le départ de « $title » a été déplacé';
  }

  @override
  String get prefsNotifyRaceStartingSoon => 'Course bientôt au départ';

  @override
  String get prefsNotifyRaceStartingSoonHint =>
      'Une notification push environ 10 minutes avant le départ d\'une course programmée à laquelle vous participez, et quand son départ est déplacé. Jamais par e-mail.';

  @override
  String get prefsNotifyParkCourseMonth => 'Mois sur les parcours de parc';

  @override
  String get prefsNotifyParkCourseMonthHint =>
      'Quand un mois se termine sur un parcours de parc que vous avez couru, un message dans votre boîte de réception avec votre meilleur temps du mois.';

  @override
  String get clubVerificationStatusTitle => 'Vérification officielle';

  @override
  String clubVerificationStatusVerified(String org, String domain) {
    return 'Vérifié comme présence officielle de $org ($domain).';
  }

  @override
  String get clubVerificationStatusVerifiedLegacy =>
      'Vérifié comme organisation officielle.';

  @override
  String clubVerificationStatusPending(String org) {
    return 'La demande pour $org attend d\'être examinée. Aucune preuve de domaine trouvée pour l\'instant.';
  }

  @override
  String clubVerificationStatusPendingProof(String org) {
    return 'La demande pour $org attend d\'être examinée. Preuve de domaine trouvée.';
  }

  @override
  String clubVerificationStatusRejected(String reason) {
    return 'La dernière demande n\'a pas été approuvée : $reason';
  }

  @override
  String clubVerificationStatusRevoked(String reason) {
    return 'Le badge a été retiré : $reason';
  }

  @override
  String get clubVerificationStatusLapsed =>
      'Le badge a été retiré après une modification du club ou de son domaine, et doit être examiné à nouveau.';

  @override
  String get clubVerificationStatusWithdrawn =>
      'La dernière demande a été retirée.';

  @override
  String get clubVerificationStatusNone => 'Non vérifié.';

  @override
  String get clubVerificationStatusWebHint =>
      'Les demandes et les preuves de domaine se gèrent sur le Web.';

  @override
  String get clubVerificationStatusLoadFailed =>
      'Impossible de charger l\'état de la vérification.';

  @override
  String get clubVerificationStatusRetry => 'Réessayer';

  @override
  String get profileNotifClubVerification =>
      'Il y a du nouveau sur la vérification de votre club';

  @override
  String profileNotifClubVerificationNamed(String club) {
    return 'Il y a du nouveau sur la vérification de $club';
  }

  @override
  String get provenanceVerifiedSource => 'Source vérifiée';

  @override
  String get provenanceVerifiedSourceTooltip =>
      'Source vérifiée : publiée par un partenaire de données d\'épreuves';

  @override
  String get provenanceTraced => 'Tracé';

  @override
  String get provenanceTracedTooltip =>
      'Tracé : dessiné par un club vérifié d\'après la carte publiée de l\'épreuve';

  @override
  String get provenanceCommunity => 'Communauté';

  @override
  String get provenanceCommunityTooltip =>
      'Communauté : ajouté par un coureur, non vérifié par l\'organisateur';

  @override
  String get courseAlertsHeading => 'Alertes de parcours';

  @override
  String get courseAlertsEmpty =>
      'Aucune alerte. Publiez-en une quand le parcours change : les coureurs qui s\'y préparent seront prévenus.';

  @override
  String get courseAlertsLoadFailed =>
      'Impossible de charger les alertes de parcours.';

  @override
  String get courseAlertsRetry => 'Réessayer';

  @override
  String get courseAlertsKindReroute => 'Déviation';

  @override
  String get courseAlertsKindClosure => 'Fermeture';

  @override
  String get courseAlertsKindDirection => 'Sens du parcours';

  @override
  String get courseAlertsKindNotice => 'Information';

  @override
  String get courseAlertsKindLabel => 'Type';

  @override
  String get courseAlertsMessageLabel => 'Ce qui change';

  @override
  String get courseAlertsPostHint =>
      'Les coureurs qui préparent cette épreuve et ceux qui ont enregistré son parcours sont prévenus une fois.';

  @override
  String get courseAlertsPost => 'Publier l\'alerte';

  @override
  String get courseAlertsPosted => 'Alerte de parcours publiée.';

  @override
  String get courseAlertsPostFailed =>
      'Impossible de publier l\'alerte. Réessayez.';

  @override
  String get courseAlertsRemove => 'Retirer';

  @override
  String courseAlertsRemoveLabel(String kind) {
    return 'Retirer l\'alerte « $kind »';
  }

  @override
  String get courseAlertsRemoved => 'Alerte de parcours retirée.';

  @override
  String get courseAlertsRemoveFailed => 'Impossible de retirer l\'alerte.';

  @override
  String get courseAlertsNotFound => 'Cette alerte n\'est plus disponible';

  @override
  String get profileNotifCourseAlert =>
      'L\'organisateur a publié une alerte de parcours';

  @override
  String profileNotifCourseAlertNamed(String club) {
    return '$club a publié une alerte de parcours';
  }

  @override
  String get reportReasonOrganiserDispute => 'Usurpe ou copie mon organisation';

  @override
  String get reportReasonOrganiserDisputeHint =>
      'Pour les propriétaires et administrateurs d\'un club vérifié. Un vérificateur décide ; rien n\'est masqué automatiquement.';

  @override
  String reportOrganiserDisputeFor(String club) {
    return 'Vous signalez pour $club.';
  }

  @override
  String get reportOrganiserDisputeClubLabel => 'Signaler pour';

  @override
  String get reportErrNotOrganiser =>
      'Seul un propriétaire ou un administrateur d\'un club vérifié peut faire ce signalement.';

  @override
  String get profileNotifOrganiserDispute =>
      'Il y a du nouveau sur un litige de nom';

  @override
  String profileNotifOrganiserDisputeNamed(String club) {
    return 'Il y a du nouveau sur un litige de nom avec $club';
  }

  @override
  String get coachShareAction => 'Partager avec le coach';

  @override
  String get coachShareTitle => 'Partager avec votre coach';

  @override
  String get coachShareIntro =>
      'Choisissez les parties de cette réponse à envoyer. Votre coach les voit comme une citation de votre Coach IA, et non comme vos propres mots.';

  @override
  String get coachShareCoachLegend => 'Envoyer à';

  @override
  String coachShareTo(String name) {
    return 'Envoi à $name';
  }

  @override
  String get coachShareParagraphsLegend => 'Parties à partager';

  @override
  String coachShareTooLong(int max) {
    return 'Cela dépasse $max caractères. Retirez une partie.';
  }

  @override
  String get coachShareLabelNote =>
      'Le texte partagé est signalé comme provenant de l\'IA dans la conversation. Rien de nouveau n\'est envoyé à l\'IA.';

  @override
  String get coachShareSend => 'Partager';

  @override
  String get coachShareSending => 'Partage…';

  @override
  String coachShareSent(String name) {
    return 'Partagé avec $name.';
  }

  @override
  String get coachShareOpenThread => 'Ouvrir la conversation';

  @override
  String get coachShareDone => 'Terminé';

  @override
  String get coachShareCardLabel => 'Réponse du Coach IA';

  @override
  String get coachShareCardFromMe =>
      'Vous avez partagé ceci depuis votre Coach IA';

  @override
  String coachShareCardFromAthlete(String name) {
    return '$name a partagé ceci depuis son Coach IA';
  }

  @override
  String get coachShareOpenSource => 'Ouvrir dans le Coach IA';

  @override
  String get coachShareUnavailable =>
      'Le partage avec votre coach n\'est pas encore disponible.';

  @override
  String get coachConsentBulletCoachAssist =>
      'Pour les coachs qui utilisent l\'assistant de coaching : ce que vous lui demandez et, uniquement pour un athlète qui l\'a autorisé sur votre lien de coaching, ses messages récents avec vous, son plan et ses prochaines séances, et ses courses récentes, utilisés uniquement pour rédiger un message visible par vous seul. Vous le modifiez et l\'envoyez vous-même, et il est marqué comme assisté par IA.';

  @override
  String get coachAssistMarker => 'Assisté par IA';

  @override
  String get coachAssistMarkerTitle =>
      'Rédigé par le coach à l\'aide d\'un brouillon d\'IA';

  @override
  String coachAssistConsentToggle(String name) {
    return 'Autoriser $name à utiliser l\'assistance IA';
  }

  @override
  String get coachAssistConsentWhat => 'Ce qui est partagé';

  @override
  String coachAssistConsentIntro(String name) {
    return 'Lorsque $name demande un brouillon à l\'assistant de coaching, Threkir envoie ceci à Anthropic, le fournisseur d\'IA, pour le rédiger :';
  }

  @override
  String get coachAssistConsentBulletThread =>
      'Vos messages récents avec ce coach (le texte et le moment de son envoi).';

  @override
  String get coachAssistConsentBulletPlan =>
      'Le plan que vous suivez : son nom, l\'épreuve visée et le temps visé, ses dates, et vos séances des deux prochaines semaines (date, type, distance ou durée, allure, et si vous les avez effectuées ou ignorées).';

  @override
  String get coachAssistConsentBulletRuns =>
      'Vos 10 activités les plus récentes : la date, la distance, le temps et le type d\'activité. Jamais votre fréquence cardiaque, votre itinéraire ni rien de ce que vous avez écrit sur une course.';

  @override
  String coachAssistConsentOutro(String name) {
    return 'Les brouillons ne sont visibles que par $name. Le coach modifie et envoie lui-même chaque message, qui est marqué comme assisté par IA. Rien n\'est envoyé tant que cette option est désactivée, et vous pouvez la désactiver à tout moment.';
  }

  @override
  String get coachAssistConsentFailed =>
      'Impossible d\'enregistrer. Réessayez.';

  @override
  String get parkGuideTitle => 'Description du parcours';

  @override
  String get parkGuidePending =>
      'Rédigé à partir des données cartographiques, pas encore vérifié sur le terrain.';

  @override
  String parkGuideChecked(String date) {
    return 'Vérifié sur le terrain le $date.';
  }

  @override
  String get parkGuideGettingThere => 'Accès';

  @override
  String parkGuideStartNamed(String name) {
    return 'Départ sur $name.';
  }

  @override
  String get parkGuideStartFireRoad => 'Départ sur le chemin forestier.';

  @override
  String get parkGuideStartRoad => 'Départ sur la route du parc.';

  @override
  String get parkGuideStartPath => 'Départ sur le sentier.';

  @override
  String get parkGuideClockwise =>
      'Courez la boucle dans le sens des aiguilles d\'une montre.';

  @override
  String get parkGuideCounterclockwise =>
      'Courez la boucle dans le sens inverse des aiguilles d\'une montre.';

  @override
  String parkGuideKeepLeft(String landmark) {
    return 'Gardez $landmark sur votre gauche.';
  }

  @override
  String parkGuideKeepRight(String landmark) {
    return 'Gardez $landmark sur votre droite.';
  }

  @override
  String get parkGuidePassCheckpoints =>
      'Passez par chaque point de contrôle dans l\'ordre, sinon la course n\'est pas chronométrée.';

  @override
  String parkGuideLeftNamed(String at, String name) {
    return '$at : tournez à gauche sur $name.';
  }

  @override
  String parkGuideRightNamed(String at, String name) {
    return '$at : tournez à droite sur $name.';
  }

  @override
  String parkGuideStraightNamed(String at, String name) {
    return '$at : continuez tout droit sur $name.';
  }

  @override
  String parkGuideLeftFireRoad(String at) {
    return '$at : tournez à gauche sur le chemin forestier.';
  }

  @override
  String parkGuideRightFireRoad(String at) {
    return '$at : tournez à droite sur le chemin forestier.';
  }

  @override
  String parkGuideStraightFireRoad(String at) {
    return '$at : continuez tout droit sur le chemin forestier.';
  }

  @override
  String parkGuideLeftRoad(String at) {
    return '$at : tournez à gauche sur la route du parc.';
  }

  @override
  String parkGuideRightRoad(String at) {
    return '$at : tournez à droite sur la route du parc.';
  }

  @override
  String parkGuideStraightRoad(String at) {
    return '$at : continuez tout droit sur la route du parc.';
  }

  @override
  String parkGuideLeftPath(String at) {
    return '$at : tournez à gauche sur le sentier.';
  }

  @override
  String parkGuideRightPath(String at) {
    return '$at : tournez à droite sur le sentier.';
  }

  @override
  String parkGuideStraightPath(String at) {
    return '$at : continuez tout droit sur le sentier.';
  }

  @override
  String parkGuideRoad(String at, String length) {
    return '$at : suivez la route sur $length. Attention aux voitures.';
  }

  @override
  String parkGuideRoadNamed(String at, String name, String length) {
    return '$at : suivez la route $name sur $length. Attention aux voitures.';
  }

  @override
  String parkGuideBridge(String at) {
    return '$at : traversez le pont.';
  }

  @override
  String parkGuideFord(String at) {
    return '$at : traversez le gué. Il n\'y a pas de pont, attendez-vous à avoir les pieds dans l\'eau.';
  }

  @override
  String parkGuideCrossRoad(String at) {
    return '$at : traversez la route. Attention aux voitures.';
  }

  @override
  String parkGuideCrossRoadNamed(String at, String name) {
    return '$at : traversez la route $name. Attention aux voitures.';
  }

  @override
  String parkGuideCrossRoadSignal(String at) {
    return '$at : traversez la route au feu.';
  }

  @override
  String parkGuideCrossRoadNamedSignal(String at, String name) {
    return '$at : traversez la route $name au feu.';
  }

  @override
  String parkGuideRail(String at) {
    return '$at : traversez la voie ferrée. Arrêtez-vous, regardez et écoutez si un train arrive.';
  }

  @override
  String parkGuideSurfacePaved(String at) {
    return '$at : revêtement goudronné à partir d\'ici.';
  }

  @override
  String parkGuideSurfaceGravel(String at) {
    return '$at : gravier à partir d\'ici.';
  }

  @override
  String parkGuideSurfaceDirt(String at) {
    return '$at : sentier en terre à partir d\'ici.';
  }

  @override
  String parkGuideSurfaceUnpaved(String at) {
    return '$at : chemin non revêtu à partir d\'ici.';
  }

  @override
  String parkGuideSurfaceBoardwalk(String at) {
    return '$at : passerelle en bois à partir d\'ici.';
  }

  @override
  String parkGuideClimb(String at, String gain, String length) {
    return '$at : montée de $gain sur $length.';
  }

  @override
  String parkGuideCheckpoint(String at, int n, int total) {
    return '$at : point de contrôle $n sur $total.';
  }

  @override
  String parkGuideTurnaround(String at) {
    return '$at : faites demi-tour et revenez par le même chemin.';
  }

  @override
  String parkGuideTurnaroundAt(String at, String landmark) {
    return '$at : faites demi-tour à l\'intersection avec $landmark et revenez par le même chemin.';
  }

  @override
  String parkGuideLap(String at, int n, int total) {
    return '$at : début du tour $n sur $total, refaites la boucle.';
  }

  @override
  String parkGuideFinish(String at) {
    return '$at : arrivée.';
  }

  @override
  String parkGuideLaps(int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total tours de la boucle.',
      one: '$total tour de la boucle.',
    );
    return '$_temp0';
  }

  @override
  String parkGuideRoadCrossings(int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other:
          '$total traversées de route sur ce parcours. Attention aux voitures.',
      one: '$total traversée de route sur ce parcours. Attention aux voitures.',
    );
    return '$_temp0';
  }

  @override
  String get parkGuideRepeatLoop => 'Refaites la boucle.';

  @override
  String parkGuideLapHeader(int n) {
    return 'Tour $n';
  }

  @override
  String parkGuideKmHeader(String from, String to) {
    return 'De $from à $to';
  }

  @override
  String get parkGuideShowAll => 'Afficher toutes les étapes';

  @override
  String get parkCourseReportAction => 'Signaler un problème sur ce parcours';

  @override
  String get parkCourseReportExplainer =>
      'Signalez-nous un danger, une fermeture ou un tracé qui quitte le sentier. Une personne chez Threkir examine chaque signalement. Un signalement ne ferme pas le parcours à lui seul.';

  @override
  String get parkCourseReportReasonLegend => 'Quel est le problème ?';

  @override
  String get parkCourseReportReasonHazard => 'Un danger sur le parcours';

  @override
  String get parkCourseReportReasonClosure =>
      'Le parcours ou le sentier est fermé';

  @override
  String get parkCourseReportReasonOffTrail =>
      'Le tracé quitte le sentier balisé';

  @override
  String get parkCourseReportReasonLandManager =>
      'Une demande du gestionnaire du site';

  @override
  String get parkCourseReportReasonLandManagerHint =>
      'Pour le personnel du parc ou de l\'organisme gestionnaire. Demandez-nous de retirer le parcours et nous le fermons sous deux jours ouvrés.';

  @override
  String get parkCourseReportReasonRightsHolder =>
      'Une demande d\'un titulaire de droits';

  @override
  String get parkCourseReportReasonRightsHolderHint =>
      'Pour le titulaire d\'un nom, d\'une marque ou de données de parcours utilisés ici, ou la personne qui agit en son nom. Dites-nous ce qui vous appartient et ce que vous souhaitez modifier. Nous accusons réception de votre demande sous deux jours ouvrés.';

  @override
  String get parkCourseReportReasonOther => 'Autre chose';

  @override
  String get parkCourseReportNotesLabel => 'Que devons-nous savoir ?';

  @override
  String get parkCourseReportNotesHint =>
      'Où sur le parcours, ce que vous avez vu et quand.';

  @override
  String get parkCourseReportEmailLabel => 'Votre e-mail (facultatif)';

  @override
  String get parkCourseReportEmailLabelRequired => 'Votre e-mail';

  @override
  String get parkCourseReportEmailHint =>
      'Seulement si vous souhaitez une réponse. Nous l\'utilisons pour répondre à ce signalement et le supprimons 30 jours après son traitement.';

  @override
  String get parkCourseReportEmailHintRequired =>
      'Obligatoire pour une demande d\'un titulaire de droits, afin que nous puissions y répondre. Nous le supprimons 30 jours après son traitement.';

  @override
  String get parkCourseReportCancel => 'Annuler';

  @override
  String get parkCourseReportSubmit => 'Envoyer le signalement';

  @override
  String get parkCourseReportSent =>
      'Merci. Votre signalement a été transmis à l\'équipe Threkir.';

  @override
  String get parkCourseReportErrorFailed =>
      'Impossible d\'envoyer le signalement. Réessayez.';

  @override
  String get parkCourseReportErrorRateLimited =>
      'Trop de signalements en ce moment. Réessayez plus tard.';

  @override
  String get parkCourseReportErrorAlreadyReported =>
      'Vous avez déjà signalé ce parcours, et ce signalement est toujours en cours.';

  @override
  String get parkCourseReportErrorNotFound =>
      'Ce parcours n\'est plus disponible.';

  @override
  String get parkCourseReportErrorInvalid =>
      'Vérifiez le signalement et réessayez.';

  @override
  String get parkCourseReportErrorEmail =>
      'Cette adresse e-mail ne semble pas valide.';

  @override
  String get parkCourseReportErrorEmailRequired =>
      'Une demande d\'un titulaire de droits nécessite une adresse e-mail pour que nous puissions y répondre.';

  @override
  String get profileNotifParkCourseReport =>
      'Un parcours de parc a été signalé';

  @override
  String get profileNotifParkCourseMonthClosed =>
      'Un mois s\'est terminé sur un parcours de parc que vous avez couru';

  @override
  String profileNotifParkCourseMonthClosedNamed(
    String course,
    String month,
    String time,
  ) {
    return '$course : le classement du mois est clos ($month). Votre meilleur temps : $time';
  }

  @override
  String rateLimitReaction(String wait) {
    return 'Vous réagissez trop rapidement — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitPhotoUpload(String wait) {
    return 'Vous avez envoyé beaucoup de photos — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitCreateGroup(String wait) {
    return 'Vous créez des groupes trop vite — veuillez patienter $wait et réessayer.';
  }

  @override
  String rateLimitInviteToGroup(String wait) {
    return 'Vous avez envoyé beaucoup d\'invitations de groupe aujourd\'hui — veuillez patienter $wait et réessayer.';
  }

  @override
  String get prefsMessageRequests => 'Demandes de message';

  @override
  String get prefsMessageRequestsHint =>
      'Permet aux personnes avec qui vous partagez un club ou un événement de vous écrire en premier. Si vous désactivez cette option, seules les personnes que vous suivez, ou qui vous suivent, pourront démarrer une conversation avec vous.';

  @override
  String get prefsMessageRequestsFailed =>
      'Impossible de modifier les demandes de message.';

  @override
  String get asyncSwitchLoadFailed =>
      'Impossible de charger ce réglage. Touchez pour réessayer.';

  @override
  String get messagesReact => 'Réagir';

  @override
  String get messagesReactPickerLabel => 'Choisir une réaction';

  @override
  String messagesReactionChipLabel(String reaction, int count) {
    return '$reaction, $count';
  }

  @override
  String get messagesReactionThumbsUp => 'Pouce levé';

  @override
  String get messagesReactionHeart => 'Cœur';

  @override
  String get messagesReactionLaugh => 'Rire';

  @override
  String get messagesReactionSurprised => 'Surpris';

  @override
  String get messagesReactionSad => 'Triste';

  @override
  String get messagesReactionFire => 'En feu';

  @override
  String get messagesReactionRefused =>
      'Vous ne pouvez pas réagir à ce message.';

  @override
  String get messagesSearchPlaceholder => 'Rechercher des messages';

  @override
  String get messagesSearchLabel => 'Rechercher dans vos messages';

  @override
  String get messagesSearchEmpty => 'Aucun message ne correspond.';

  @override
  String get messagesSearchFailed =>
      'Impossible de rechercher dans vos messages. Réessayez.';

  @override
  String get messagesPhotoAttach => 'Joindre une photo';

  @override
  String get messagesPhotoRemove => 'Retirer la photo';

  @override
  String get messagesPhotoDraftAlt => 'Photo à envoyer';

  @override
  String get messagesPhotoAlt => 'Photo du message';

  @override
  String get messagesPhotoProcessing => 'Préparation de la photo…';

  @override
  String get messagesPhotoRejected => 'Cette photo n\'a pas pu être envoyée.';

  @override
  String get messagesPhotoUnavailableToView => 'Photo indisponible';

  @override
  String get messagesPhotoPreview => 'Photo';

  @override
  String get messagesPhotoTooLarge =>
      'Cette photo est trop volumineuse pour être envoyée.';

  @override
  String get messagesPhotoUnreadable =>
      'Ce fichier n\'a pas pu être lu comme une photo.';

  @override
  String get messagesPhotoUnavailable =>
      'Les photos dans les messages ne sont pas encore disponibles.';

  @override
  String get messagesPhotoUploadFailed =>
      'Impossible d\'envoyer la photo. Réessayez.';

  @override
  String get messagesPhotoSendNotAllowed =>
      'Vous pouvez envoyer des photos aux personnes que vous suivez ou qui vous suivent, ou dans une conversation qu\'elles ont acceptée, sauf si l\'un de vous a bloqué l\'autre.';

  @override
  String get messagesLinkOpenFailed => 'Impossible d\'ouvrir ce lien.';

  @override
  String get groupsNewGroup => 'Nouveau groupe';

  @override
  String get groupsGroupFallback => 'Groupe';

  @override
  String groupsMemberCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count membres',
      one: '$count membre',
    );
    return '$_temp0';
  }

  @override
  String groupsMembersTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count membres',
      one: '$count membre',
    );
    return '$_temp0';
  }

  @override
  String get groupsMembersButton => 'Membres';

  @override
  String get groupsYouLeftPreview => 'Vous avez quitté ce groupe';

  @override
  String groupsRenamedPreview(String title) {
    return 'Groupe renommé en $title';
  }

  @override
  String get groupsNoMessagesYet => 'Pas encore de messages';

  @override
  String get groupsInvitesHeading => 'Invitations de groupe';

  @override
  String groupsInviteLine(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count membres',
      one: '$count membre',
    );
    return '$name vous a invité · $_temp0';
  }

  @override
  String get groupsInviteAccept => 'Rejoindre';

  @override
  String get groupsInviteDecline => 'Refuser';

  @override
  String get groupsInviteReport => 'Signaler';

  @override
  String groupsInviteAcceptedToast(String title) {
    return 'Vous avez rejoint $title';
  }

  @override
  String get groupsInviteDeclinedToast => 'Invitation refusée';

  @override
  String groupsInviteActionFailed(String error) {
    return 'Impossible de répondre à l\'invitation : $error';
  }

  @override
  String groupsInviteDeclineConfirmTitle(String title) {
    return 'Refuser l\'invitation à $title ?';
  }

  @override
  String get groupsInviteDeclineConfirmMessage =>
      'Vous ne rejoindrez pas le groupe, et il ne pourra pas vous réinviter pendant 14 jours. Personne n\'est informé de la raison.';

  @override
  String get groupsCreateTitle => 'Nouveau groupe';

  @override
  String get groupsTitleLabel => 'Nom du groupe';

  @override
  String get groupsCreateHint =>
      'Choisissez au moins deux personnes. Chacune reçoit une invitation et ne rejoint le groupe que si elle accepte. Les messages sont visibles à partir de l\'arrivée dans le groupe.';

  @override
  String get groupsCreateSubmit => 'Créer le groupe';

  @override
  String get groupsCreating => 'Création…';

  @override
  String groupsCreatedToast(String title) {
    return '$title créé. Invitations envoyées.';
  }

  @override
  String get groupsCreateFailed => 'Impossible de créer le groupe.';

  @override
  String get groupsPeopleLoadFailed =>
      'Impossible de charger les personnes que vous pouvez inviter.';

  @override
  String get groupsPeopleEmpty =>
      'Personne à inviter pour l\'instant. Vous pouvez inviter les personnes que vous suivez ou qui vous suivent.';

  @override
  String get groupsPeopleSearch => 'Rechercher des personnes';

  @override
  String groupsPeopleSelected(int count, int max) {
    return '$count sur $max sélectionnées';
  }

  @override
  String get groupsPeopleNoMatches => 'Personne ne correspond à ce nom.';

  @override
  String groupsPeopleFull(int max) {
    return 'Un groupe compte au plus 32 personnes, invitations comprises. Vous pouvez encore en inviter $max.';
  }

  @override
  String get groupsUnavailable =>
      'Les conversations de groupe ne sont pas disponibles pour le moment.';

  @override
  String get groupsNotFound => 'Ce groupe n\'est pas disponible.';

  @override
  String get groupsNotAvailable => 'Ce groupe n\'est pas disponible.';

  @override
  String get groupsActionRefused =>
      'Vous ne pouvez pas faire cela dans ce groupe.';

  @override
  String get groupsInviteRefused =>
      'L\'une de ces personnes ne peut pas être invitée.';

  @override
  String get groupsCapReached =>
      'Un groupe compte au plus 32 personnes, invitations comprises.';

  @override
  String get groupsTitleInvalid =>
      'Un nom de groupe fait de 1 à 60 caractères.';

  @override
  String get groupsSendNotAllowed =>
      'Vous ne pouvez pas écrire dans ce groupe.';

  @override
  String groupsActionFailed(String error) {
    return 'Cela n\'a pas fonctionné : $error';
  }

  @override
  String get groupsHistoryNote =>
      'Les messages antérieurs à votre arrivée ne sont pas affichés.';

  @override
  String get groupsEmptyThread => 'Pas encore de messages. Dites bonjour.';

  @override
  String get groupsBlockedPlaceholder =>
      'Message d\'une personne que vous avez bloquée';

  @override
  String groupsRenamedLine(String name, String title) {
    return '$name a renommé le groupe en $title';
  }

  @override
  String groupsRenamedLineYou(String title) {
    return 'Vous avez renommé le groupe en $title';
  }

  @override
  String get groupsLeftNotice =>
      'Vous avez quitté ce groupe. Vous pouvez toujours retirer vos propres messages.';

  @override
  String groupsComposerLabel(String title) {
    return 'Message à $title';
  }

  @override
  String get groupsLeave => 'Quitter';

  @override
  String groupsLeaveConfirmTitle(String title) {
    return 'Quitter $title ?';
  }

  @override
  String get groupsLeaveConfirmMessage =>
      'Vous ne verrez plus les messages du groupe, immédiatement, et il vous faudra une nouvelle invitation pour revenir. Vos propres messages restent dans le groupe jusqu\'à ce que vous les retiriez. Ce qui se trouve déjà sur les appareils des autres membres y reste.';

  @override
  String groupsLeftToast(String title) {
    return 'Vous avez quitté $title';
  }

  @override
  String get groupsRename => 'Renommer';

  @override
  String get groupsRenameSave => 'Enregistrer';

  @override
  String get groupsRenamedToast => 'Groupe renommé';

  @override
  String get groupsInviteMore => 'Inviter';

  @override
  String groupsInviteSend(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Inviter $count personnes',
      one: 'Inviter $count personne',
    );
    return '$_temp0';
  }

  @override
  String groupsInvitedToast(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count invitations envoyées',
      one: '$count invitation envoyée',
    );
    return '$_temp0';
  }

  @override
  String get groupsRoleInvited => 'Invité';

  @override
  String get groupsYouSuffix => '(vous)';

  @override
  String get groupsMakeAdmin => 'Nommer admin';

  @override
  String get groupsRemoveAdmin => 'Retirer le rôle d\'admin';

  @override
  String groupsMadeAdminToast(String name) {
    return '$name est maintenant admin';
  }

  @override
  String groupsRemovedAdminToast(String name) {
    return '$name n\'est plus admin';
  }

  @override
  String get groupsMakeOwner => 'Nommer propriétaire';

  @override
  String groupsTransferConfirmTitle(String name) {
    return 'Nommer $name propriétaire ?';
  }

  @override
  String get groupsTransferConfirmMessage =>
      'Vous devenez admin. Seul le nouveau propriétaire peut vous rendre ce rôle.';

  @override
  String groupsTransferredToast(String name) {
    return '$name est maintenant propriétaire';
  }

  @override
  String get groupsRemove => 'Retirer';

  @override
  String groupsRemoveConfirmTitle(String name) {
    return 'Retirer $name du groupe ?';
  }

  @override
  String get groupsRemoveConfirmMessage =>
      'Cette personne ne voit plus les messages du groupe, immédiatement, et il lui faudra une nouvelle invitation pour revenir. Ses propres messages restent. Elle n\'apprend pas qui l\'a retirée.';

  @override
  String groupsRemovedToast(String name) {
    return '$name a été retiré';
  }

  @override
  String get groupsCancelInvite => 'Annuler l\'invitation';

  @override
  String groupsCancelInviteConfirmTitle(String name) {
    return 'Annuler l\'invitation de $name ?';
  }

  @override
  String get groupsCancelInviteConfirmMessage =>
      'Cette personne ne pourra plus rejoindre le groupe avec elle. Vous pourrez l\'inviter de nouveau plus tard.';

  @override
  String groupsInviteCancelledToast(String name) {
    return 'Invitation de $name annulée';
  }

  @override
  String profileNotifGroupMessage(String name) {
    return '$name a écrit dans un groupe';
  }

  @override
  String profileNotifGroupInvite(String name) {
    return '$name vous a invité dans un groupe';
  }

  @override
  String get filterBarFilters => 'Filtres';

  @override
  String filterBarFiltersCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Filtres, $count actifs',
      one: 'Filtres, $count actif',
    );
    return '$_temp0';
  }

  @override
  String filterBarRemoveFilter(String filter) {
    return 'Retirer le filtre : $filter';
  }

  @override
  String get filterBarDone => 'Terminé';

  @override
  String get filterBarSurface => 'Surface';

  @override
  String get filterBarDistance => 'Distance';

  @override
  String get filterBarSort => 'Trier';

  @override
  String get filterBarSource => 'Source';

  @override
  String get runsSearchHint => 'Rechercher des courses';

  @override
  String get filterBarRegion => 'Région';

  @override
  String get runCourseTimingStarted => 'Chrono lancé';

  @override
  String runCourseFinished(String time) {
    return 'Arrivée ! $time';
  }

  @override
  String get runCourseStoppedShort =>
      'Ce ne sera pas compté comme un temps sur le parcours. Votre course est quand même enregistrée.';

  @override
  String get runDetailParkCourseAttempts => 'Parcours de parc sans temps';

  @override
  String runDetailParkCourseAttemptStoppedShort(
    String course,
    String progress,
    String total,
  ) {
    return '$course : pas de temps. Vous avez couru $progress sur $total. Courez tout le parcours pour obtenir un temps.';
  }

  @override
  String runDetailParkCourseAttemptSkippedCheckpoint(
    String course,
    int n,
    int count,
  ) {
    return '$course : pas de temps. Vous avez manqué le point de contrôle $n sur $count. Restez sur le tracé du parcours pour passer par chacun.';
  }

  @override
  String runDetailParkCourseAttemptOffCourse(String course) {
    return '$course : pas de temps. Vous vous êtes trop éloigné du parcours. Restez sur le tracé du parcours.';
  }

  @override
  String runDetailParkCourseAttemptGpsGap(String course) {
    return '$course : pas de temps. Votre enregistrement présente une interruption au moment où vous avez atteint l\'arrivée, nous n\'avons donc pas pu le chronométrer. Continuez d\'enregistrer jusqu\'à avoir franchi la ligne.';
  }

  @override
  String runDetailParkCourseAttemptWrongDirection(String course) {
    return '$course : pas de temps. Vous l\'avez couru dans le mauvais sens. Suivez les flèches sur la carte du parcours.';
  }

  @override
  String get runDetailParkCourseStanding => 'Temps de parcours hors classement';

  @override
  String runDetailParkCourseExcluded(
    String course,
    String time,
    String reason,
  ) {
    return '$course : votre temps de $time n\'est pas au classement. $reason';
  }

  @override
  String runDetailParkCourseExcludedNoReason(String course, String time) {
    return '$course : votre temps de $time n\'est pas au classement.';
  }

  @override
  String runDetailParkCourseUnderReview(
    String course,
    String time,
    String reason,
  ) {
    return '$course : votre temps de $time est en cours d\'examen et reste hors classement jusqu\'à ce que quelqu\'un l\'ait vérifié. $reason';
  }

  @override
  String runDetailParkCourseUnderReviewNoReason(String course, String time) {
    return '$course : votre temps de $time est en cours d\'examen et reste hors classement jusqu\'à ce que quelqu\'un l\'ait vérifié.';
  }

  @override
  String runDetailParkCourseOffBoardActivity(String activity) {
    return 'Les temps de parcours de cette sortie ne sont pas aux classements car son type d\'activité est $activity. Les classements ne comptent que la course, la marche et la randonnée à pied.';
  }

  @override
  String get runDetailParkCourseOffBoardManual =>
      'Les temps de parcours de cette sortie ne sont pas aux classements car elle a été saisie à la main. Les classements ne comptent que les sorties enregistrées.';

  @override
  String get runDetailParkCourseOffBoardTrainer =>
      'Les temps de parcours de cette sortie ne sont pas aux classements car elle a été faite sur tapis ou home trainer. Les classements ne comptent que les sorties sur le parcours lui-même.';

  @override
  String get runDetailParkCourseOffBoardFlagged =>
      'Les temps de parcours de cette sortie ne sont pas aux classements car Strava a signalé l\'activité. Les activités signalées ne comptent pas.';

  @override
  String get runDetailParkCourseOffBoardImported =>
      'Les temps de parcours de cette sortie ne sont pas aux classements en raison de la façon dont elle a été importée. Les classements ne comptent que les sorties enregistrées.';

  @override
  String get runDetailParkCourseRechecking =>
      'Vos temps de parcours sont revérifiés après le changement de type d\'activité. Cela peut prendre quelques minutes.';

  @override
  String get runDetailParkCourseAppealAction => 'Demander un examen';

  @override
  String get runDetailBoardPromptTitle =>
      'Afficher cette course au classement ?';

  @override
  String runDetailBoardPromptBody(String course, String time) {
    return 'Les autres ne voient pas votre temps de $time sur $course, car cette course est privée. La rendre publique montre la course et sa trace à tout le monde, sans les parties situées dans vos zones de confidentialité.';
  }

  @override
  String get runDetailBoardPromptNotNow => 'Pas maintenant';

  @override
  String get runDetailParkCourseAppealTitle => 'Demander un examen ?';

  @override
  String get runDetailParkCourseAppealBody =>
      'Dites-nous pourquoi ce temps est correct. Une personne l\'examine et décide. La demande ne remet pas le temps au classement à elle seule.';

  @override
  String get runDetailParkCourseAppealNoteLabel =>
      'Pourquoi ce temps est-il correct ?';

  @override
  String get runDetailParkCourseAppealSubmit => 'Envoyer';

  @override
  String get runDetailParkCourseAppealSent =>
      'Envoyé. Une personne va examiner ce temps.';

  @override
  String get runDetailParkCourseAppealRequested => 'Examen demandé';

  @override
  String get runDetailParkCourseAppealErrorAlready =>
      'Vous avez déjà demandé un examen de ce temps.';

  @override
  String get runDetailParkCourseAppealErrorGone =>
      'Ce temps ne peut plus être examiné. Rechargez la page pour voir où il en est.';

  @override
  String get runDetailParkCourseAppealErrorFailed =>
      'Impossible d\'envoyer la demande. Réessayez.';

  @override
  String get runDetailParkCourseAppealReviewed =>
      'Examiné : une personne a vérifié ce temps et l\'a laissé hors du classement.';

  @override
  String get runDetailParkCourseAppealNoteOptional => 'Facultatif';

  @override
  String get runDetailParkCourseAppealErrorReviewed =>
      'Une personne a déjà examiné ce temps. Vous pourrez redemander si quelque chose change.';

  @override
  String get runDetailParkCourseActivityAction => 'Changer le type d\'activité';

  @override
  String get runDetailParkCourseActivityTitle =>
      'Changer le type de cette activité ?';

  @override
  String get runDetailParkCourseActivityBody =>
      'Choisissez ce que vous avez fait. Les temps de parcours sont ensuite revérifiés pour les classements, ce qui peut prendre quelques minutes.';

  @override
  String get runDetailParkCourseActivitySubmit => 'Changer';

  @override
  String get runDetailParkCourseActivitySaved =>
      'Type d\'activité changé. Vos temps de parcours sont revérifiés.';

  @override
  String get runDetailParkCourseActivityConflict =>
      'Le type de cette activité a été changé ailleurs. Vérifiez-le et réessayez.';

  @override
  String get runDetailParkCourseActivityFailed =>
      'Impossible de changer le type d\'activité. Réessayez.';

  @override
  String runDetailParkCourseAttemptMockedLocation(String course) {
    return '$course : pas de temps. Une partie de votre position venait d\'une application de position fictive, le temps ne peut donc pas compter. Désactivez la position fictive et enregistrez à nouveau le parcours.';
  }

  @override
  String runDetailParkCourseAttemptProgress(String progress, String total) {
    return '$progress sur $total';
  }

  @override
  String get runDetailParkCourseAttemptProgressLabel =>
      'Distance parcourue sur le parcours';

  @override
  String runCourseOffCourseCheckpoint(int number) {
    return 'Vous êtes sorti du parcours. Revenez au point de contrôle $number.';
  }

  @override
  String get runCourseOffCourseLine =>
      'Vous êtes sorti du parcours. Revenez sur le tracé.';

  @override
  String runCourseTimingStartedNamed(String course) {
    return 'Chrono lancé : $course';
  }

  @override
  String runCourseToStart(String distance) {
    return '$distance jusqu\'au départ';
  }

  @override
  String get runCourseInStartBox => 'Dans la zone de départ';

  @override
  String runCourseChipName(String name) {
    return '$name ·';
  }

  @override
  String get runCourseTimingHint =>
      'Le chrono se lance quand vous quittez la zone de départ.';

  @override
  String runCourseCheckpointLabel(int number) {
    return 'Point de contrôle $number';
  }

  @override
  String runCourseCheckpointPassedLabel(int number) {
    return 'Point de contrôle $number, franchi';
  }

  @override
  String get exploreTitle => 'Explorer';

  @override
  String get exploreSearchHint => 'Rechercher un nom ou un lieu…';

  @override
  String get exploreSearchPlacesHeading => 'Lieux';

  @override
  String get exploreLayerRoutes => 'Itinéraires';

  @override
  String get exploreLayerRaces => 'Courses';

  @override
  String get exploreTagRace => 'Course';

  @override
  String get exploreLayerSegments => 'Segments';

  @override
  String get exploreNothingShown => 'Rien d\'affiché';

  @override
  String get exploreShowOnMap => 'Afficher sur la carte';

  @override
  String get exploreLayerRoutesNote =>
      'Parcours publics partagés par des coureurs';

  @override
  String get exploreLayerParksNote =>
      'Parcours chronométrés avec classements de saison';

  @override
  String get exploreLayerRacesNote => 'Courses à venir avec un lieu';

  @override
  String get exploreLayerEvents => 'Événements de clubs';

  @override
  String get exploreLayerEventsNote =>
      'Sorties publiques des clubs, épinglées au club';

  @override
  String get exploreTagEvents => 'Événements du club';

  @override
  String exploreEventCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count événements',
      one: '$count événement',
    );
    return '$_temp0';
  }

  @override
  String exploreEventNext(String when) {
    return 'Prochain : $when';
  }

  @override
  String get exploreWhichClub => 'Quel club ?';

  @override
  String exploreClubCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count clubs',
      one: '$count club',
    );
    return '$_temp0';
  }

  @override
  String get exploreLayerSegmentsNote =>
      'Tronçons chronométrés avec classements';

  @override
  String exploreInView(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count en vue',
      one: '$count en vue',
    );
    return '$_temp0';
  }

  @override
  String get exploreInViewCapped => '100+ en vue';

  @override
  String get exploreEveryLayerOff =>
      'Tous les calques sont désactivés. Activez-en un dans Filtres pour voir ce qu\'il y a ici.';

  @override
  String get exploreLoadFailed => 'Impossible de charger ce qui est ici.';

  @override
  String get exploreNothingHere => 'Rien ici';

  @override
  String get exploreNothingHereHint =>
      'Déplacez la carte, dézoomez ou changez les filtres. Le plus proche est ci-dessous.';

  @override
  String get exploreNearestRoute => 'Itinéraire le plus proche';

  @override
  String get exploreNearestPark => 'Parc le plus proche';

  @override
  String get exploreNearestRace => 'Course la plus proche';

  @override
  String get exploreNearestEvent => 'Événement de club le plus proche';

  @override
  String get exploreNearestSegment => 'Segment le plus proche';

  @override
  String get exploreBuildRouteHere => 'Créer un itinéraire ici';

  @override
  String get exploreMapZoomIn => 'Zoomer';

  @override
  String get exploreOpenPark => 'Ouvrir le parc';

  @override
  String get exploreOpenSegment => 'Ouvrir le segment';

  @override
  String get exploreOpenRace => 'Page de la course';

  @override
  String get exploreZoomTo => 'Zoomer dessus';

  @override
  String get exploreWhichPark => 'Quel parc ?';

  @override
  String get exploreMapViewMine => 'Mes itinéraires';

  @override
  String get exploreMapViewRoutes => 'Explorer les itinéraires';

  @override
  String get exploreMapBackToMap => 'Retour à la carte';

  @override
  String get exploreMapOfficialCourse => 'Parcours officiel';

  @override
  String get exploreMapWhichRoute => 'Quel itinéraire ?';

  @override
  String get exploreMapWhichRace => 'Quelle course ?';

  @override
  String get exploreMapWhichSegment => 'Quel segment ?';

  @override
  String get exploreMapEmptyRoutesHint =>
      'Déplacez la carte ou dézoomez pour en voir plus.';

  @override
  String get exploreMapZoomOut => 'Dézoomer';

  @override
  String get exploreMapLoadFailed =>
      'Impossible de charger les itinéraires sur la carte.';

  @override
  String get exploreMapDetails => 'Détails';

  @override
  String get exploreMapRunThisRoute => 'Courir cet itinéraire';

  @override
  String get exploreMapRunFailed =>
      'Impossible de charger cet itinéraire. Vérifiez votre connexion et réessayez.';

  @override
  String get exploreMapRunRecording =>
      'Terminez d\'abord la course en cours d\'enregistrement, puis chargez cet itinéraire.';

  @override
  String get prefsCueParkCourse => 'Parcours de parc';

  @override
  String get prefsCueParkCourseSubtitle =>
      'Début du chrono, chaque point de contrôle et votre temps d\'arrivée sur un parcours de parc';

  @override
  String get prefsCueParkCourseInfo =>
      'Parle pendant que vous courez un parcours de parc : quand votre temps démarre en quittant la zone de départ verte, à chaque point de contrôle, et votre temps de parcours en entrant dans la zone d\'arrivée rouge. Exemple : « Point de contrôle 2 sur 6. » Si vous dépassez un point de contrôle sans y passer, il vous prévient que la course ne comptera pas à moins de revenir.';

  @override
  String runCourseCheckpoint(int number, int count) {
    return 'Point de contrôle $number sur $count';
  }

  @override
  String runCourseMissedCheckpoint(int number) {
    return 'Point de contrôle $number manqué. Revenez-y, sinon cette course ne comptera pas.';
  }

  @override
  String get boardFlagAction => 'Signaler ce temps';

  @override
  String get parkCourseVerifiedBadge => 'Vérifié';

  @override
  String get parkCourseVerifiedHint =>
      'Enregistré en direct avec l\'app ou une montre';

  @override
  String get boardFlagTitle => 'Signaler ce temps ?';

  @override
  String get boardFlagBody =>
      'Dites-nous ce qui semble incorrect. Si plusieurs coureurs signalent le même temps, il sort du classement le temps d\'une vérification. Le coureur ne sait pas qui l\'a signalé.';

  @override
  String get boardFlagReason => 'Motif : données douteuses';

  @override
  String get boardFlagNoteLabel => 'Qu\'est-ce qui semble incorrect ?';

  @override
  String get boardFlagSubmit => 'Signaler le temps';

  @override
  String get boardFlagSent => 'Merci. Nous allons vérifier.';

  @override
  String get boardFlagErrorAlreadyFlagged => 'Vous avez déjà signalé ce temps.';

  @override
  String get boardFlagErrorGone => 'Ce temps n\'est plus au classement.';

  @override
  String get boardFlagErrorFailed =>
      'Impossible d\'envoyer le signalement. Réessayez.';

  @override
  String listAndPair(String first, String second) {
    return '$first et $second';
  }

  @override
  String listAndMiddle(String first, String second) {
    return '$first, $second';
  }

  @override
  String listAndEnd(String first, String second) {
    return '$first et $second';
  }

  @override
  String get coachingReviewDescription =>
      'Voir ses courses et l\'avancement de son plan';

  @override
  String get gearRotationManageDescription =>
      'Choisir l\'équipement de cette rotation';

  @override
  String get gearRotationRenameDescription =>
      'Donner un nouveau nom à cette rotation';

  @override
  String get gearRetireDescription =>
      'Ne plus le proposer pour les nouvelles courses';

  @override
  String get gearRestoreDescription =>
      'Le proposer à nouveau pour les nouvelles courses';

  @override
  String get planDetailDuplicateWeekDescription =>
      'Insérer une copie et décaler les semaines suivantes';

  @override
  String get planDetailMarkRecoveryDescription =>
      'Alléger cette semaine pour récupérer';

  @override
  String get planDetailRepeatWeekDescription =>
      'Refaire les séances de cette semaine la semaine prochaine';

  @override
  String get integrationsSyncNowDescription =>
      'Récupérer vos dernières activités Strava';

  @override
  String get integrationsStravaSyncHistoryDescription =>
      'Importer des activités plus anciennes';

  @override
  String get integrationsDisconnectDescription =>
      'Arrêter la synchronisation avec Strava';

  @override
  String get devicesRenameDescription => 'Donner un nouveau nom à cet appareil';

  @override
  String get devicesEditOverridesDescription =>
      'Réglages propres à cet appareil';

  @override
  String get routeDetailShareLinkDescription =>
      'Un lien que tout le monde peut ouvrir';

  @override
  String get routeDetailSendToFollowerDescription =>
      'L\'envoyer en message privé';

  @override
  String get routeDetailShareAsImageDescription =>
      'Une image de la carte et de ses statistiques';

  @override
  String get routeDetailShareAsGpxDescription =>
      'Un fichier pour une montre ou une autre appli';

  @override
  String get routeDetailShareAsGpxMarkersDescription =>
      'GPX avec vos repères comme points de passage';

  @override
  String get routeDetailShareAsKmlDescription =>
      'Pour Google Earth et les outils de cartographie';

  @override
  String get routeDetailSendToWatchDescription => 'La suivre sur votre montre';

  @override
  String get routeDetailSendToAppleWatchDescription =>
      'La suivre sur votre Apple Watch';

  @override
  String get eventResultApproveDescription => 'Marquer ce temps comme vérifié';

  @override
  String get eventResultUnverifyDescription =>
      'Retirer la vérification de ce temps';

  @override
  String get eventResultEditDescription => 'Corriger le temps ou ses détails';

  @override
  String get messagesMuteDescription =>
      'Plus de notifications de cette discussion';

  @override
  String get messagesUnmuteDescription =>
      'Recevoir à nouveau les notifications de cette discussion';

  @override
  String get messagesArchiveDescription =>
      'La retirer de votre boîte de réception';

  @override
  String get messagesUnarchiveDescription =>
      'La remettre dans votre boîte de réception';

  @override
  String get messagesMarkUnreadDescription =>
      'La garder signalée pour y revenir';

  @override
  String get groupsMakeAdminDescription => 'Pourra gérer les membres du groupe';

  @override
  String get groupsRemoveAdminDescription =>
      'Reste dans le groupe comme membre';

  @override
  String get groupsMakeOwnerDescription => 'Lui confier le groupe';

  @override
  String get historyAddPastRunDescription => 'Une course faite sans l\'appli';

  @override
  String get dashboardImportRunsDescription =>
      'Depuis Strava, Garmin, Santé ou des fichiers GPX';

  @override
  String get coachHistoryDescription => 'Vos conversations précédentes';

  @override
  String get guidedRunsDescription =>
      'Des courses avec un coach dans l\'oreille';

  @override
  String get coachingDescription =>
      'Entraîner d\'autres coureurs ou trouver un coach';

  @override
  String get gymRoutineRepeatLastDescription =>
      'Enregistrer à nouveau cette séance aujourd\'hui';

  @override
  String get gymRoutineSaveAsRoutineDescription =>
      'Réutiliser ces exercices la prochaine fois';

  @override
  String get routeBuilderGenerateLoopDescription =>
      'Créer une boucle de la distance choisie';

  @override
  String get routeBuilderPointListDescription =>
      'Voir et modifier chaque point dans l\'ordre';

  @override
  String get routeDetailBookmarkRouteDescription =>
      'La garder avec vos itinéraires enregistrés';

  @override
  String get routeDetailRemoveBookmarkDescription =>
      'La retirer de vos itinéraires enregistrés';

  @override
  String get routeDetailSaveForOfflineDescription =>
      'Garder la carte sur ce téléphone pour les zones sans réseau';

  @override
  String get routeDetailRemoveOfflineSaveDescription =>
      'Libérer l\'espace occupé sur ce téléphone';

  @override
  String get courseDriveDescription =>
      'Aller en voiture à chaque point avec des notes vocales';

  @override
  String get routeDetailStarForWatchDescription =>
      'L\'ajouter à la liste d\'itinéraires de votre montre';

  @override
  String get routeDetailUnstarRouteDescription =>
      'La retirer de la liste d\'itinéraires de votre montre';

  @override
  String get routeDetailMakePublicDescription =>
      'Tout le monde peut la trouver et la courir';

  @override
  String get routeDetailMakePrivateDescription => 'Vous seul pouvez la voir';

  @override
  String get routeDetailTransferToClubDescription =>
      'La confier à l\'un de vos clubs';

  @override
  String get routeDetailManageClubDescription => 'Changer le club propriétaire';

  @override
  String get runDetailSharePrDescription =>
      'Une carte pour votre nouveau record';

  @override
  String get runDetailSaveAsRouteDescription =>
      'Refaire le même parcours plus tard';

  @override
  String get runDetailMakePublicDescription =>
      'Les autres pourront voir cette course';

  @override
  String get runDetailMakePrivateDescription =>
      'Seuls vous et votre coach, si vous en avez un, pourrez voir cette course';

  @override
  String get runDetailRecalculateDistanceDescription =>
      'La mesurer à nouveau à partir de la trace GPS';

  @override
  String get simWatchPushWorkoutDescription =>
      'Envoyer la séance du jour à la montre';

  @override
  String get simWatchPushCourseDescription => 'Envoyer un parcours à suivre';

  @override
  String get simWatchPushRoadbookDescription =>
      'Envoyer les notes de chaque tronçon';

  @override
  String get watchScreensDescription => 'Choisir ce que montre chaque écran';

  @override
  String get planDetailAdjustPlanDescription =>
      'Changer vos jours, votre volume ou votre objectif';

  @override
  String get planDetailEditDetailsDescription =>
      'Son nom, ses notes et sa course';

  @override
  String get planDetailShiftDatesDescription =>
      'Avancer ou reculer toutes les séances';

  @override
  String get planDetailChangeRaceDateDescription =>
      'Adapter le plan à une nouvelle date de course';

  @override
  String get planDetailExportMarkdownDescription =>
      'Un fichier texte à lire ou imprimer';

  @override
  String get planDetailExportJsonDescription =>
      'Un fichier de données pour d\'autres applis';

  @override
  String get planDetailRestartPlanDescription =>
      'Recommencer à la première semaine';

  @override
  String get planDetailAssignedByDescription =>
      'Voir le coach qui a créé ce plan';

  @override
  String get updateRequiredTitle => 'Mise à jour requise';

  @override
  String get updateRequiredBody =>
      'Cette version de Threkir n\'est plus prise en charge. Mettez l\'application à jour pour continuer à enregistrer et synchroniser vos activités. Vos activités enregistrées restent sur ce téléphone.';

  @override
  String get updateRequiredAction => 'Mettre à jour Threkir';

  @override
  String get updateRecommendedMessage =>
      'Une nouvelle version de Threkir est disponible.';

  @override
  String get updateRecommendedAction => 'Mettre à jour';

  @override
  String get updateStoreFailed =>
      'Impossible d\'ouvrir la boutique. Mettez Threkir à jour depuis l\'application de la boutique.';

  @override
  String get collectionsTitle => 'Collections';

  @override
  String get collectionsAll => 'Toutes les collections';

  @override
  String get collectionsLoading => 'Chargement des collections…';

  @override
  String get collectionsFailed =>
      'Impossible de charger les collections. Vérifiez votre connexion et réessayez.';

  @override
  String get collectionsDetailFailed =>
      'Impossible de charger cette collection. Vérifiez votre connexion et réessayez.';

  @override
  String get collectionsEmptyTitle => 'Pas encore de collections';

  @override
  String get collectionsEmptyBody =>
      'Les collections de parcs à cocher apparaîtront ici. D\'ici là, cours n\'importe quel parcours de parc depuis Courses et parcours.';

  @override
  String collectionsProgress(int done, int total) {
    return '$done sur $total';
  }

  @override
  String get collectionsProgressFailed =>
      'La progression n\'a pas pu être chargée.';

  @override
  String get collectionsSignIn =>
      'Connectez-vous pour voir dans quels parcs vous avez couru.';

  @override
  String get collectionsClosedForNow => 'Fermé pour le moment';

  @override
  String get collectionsUnitDone => 'Fait';

  @override
  String collectionsPartOf(String collections) {
    return 'Fait partie de : $collections';
  }

  @override
  String get collectionsChecklistEmpty =>
      'Pas encore de parcs dans cette collection.';

  @override
  String get collectionsNearTitle => 'Parcs près de vous';

  @override
  String get collectionsNearIntro =>
      'Calculé sur cet appareil à partir du lieu qu\'il connaît déjà. Rien n\'est enregistré.';

  @override
  String get collectionsNearLocating => 'Localisation en cours…';

  @override
  String get collectionsNearRadius => 'Dans un rayon de';

  @override
  String get collectionsNearUnknown => 'Impossible de déterminer où vous êtes.';

  @override
  String collectionsNearEmpty(String radius) {
    return 'Aucun parc avec un parcours dans un rayon de $radius.';
  }

  @override
  String collectionsNearAway(String distance) {
    return 'à $distance';
  }

  @override
  String get collectionsNearParksFailed => 'Impossible de charger les parcs.';

  @override
  String get collectionsSavedPlaceSave => 'Enregistrer ce lieu';

  @override
  String get collectionsSavedPlaceUseUnnamed => 'Utiliser mon lieu enregistré';

  @override
  String get collectionsSavedPlaceFromUnnamed => 'Depuis votre lieu enregistré';

  @override
  String get collectionsSavedPlaceForget => 'Oublier le lieu enregistré';

  @override
  String get collectionsSavedPlaceNote =>
      'Un lieu enregistré est conservé sur votre compte à environ 1 km près, et vous seul pouvez le voir. Les badges des parcs du coin comptent les parcs autour.';

  @override
  String get collectionsSavedPlaceSaved => 'Lieu enregistré.';

  @override
  String get collectionsSavedPlaceSaveFailed =>
      'Impossible d\'enregistrer le lieu. Réessayez.';

  @override
  String get collectionsSavedPlaceForgetFailed =>
      'Impossible d\'oublier le lieu enregistré. Réessayez.';

  @override
  String get exploreShowAllParks => 'Afficher tous les parcs';

  @override
  String get exploreYourPlace => 'Votre position';

  @override
  String get parksEndsGetDirectionsCarPark => 'Itinéraire jusqu\'au parking';

  @override
  String get parksEndsGetDirectionsTrail => 'Itinéraire jusqu\'au sentier';

  @override
  String parksWalkInFromCarPark(String distance) {
    return 'Garez-vous sur le parking puis, depuis le début du sentier, marchez $distance jusqu\'au départ.';
  }

  @override
  String parksWalkInFromTrail(String distance) {
    return 'Depuis le début du sentier, marchez $distance jusqu\'au départ.';
  }

  @override
  String get parksLegendWalkIn => 'Marche jusqu\'au départ';

  @override
  String get racesSubmitRaceDescription =>
      'Une épreuve qui n\'est pas encore dans la liste';

  @override
  String get nearYouTitle => 'Près de vous';

  @override
  String get nearYouWeekTitle => 'Cette semaine près de vous';

  @override
  String get nearYouSeeMap => 'Voir la carte';

  @override
  String nearYouNearPlace(String place) {
    return 'Près de $place';
  }

  @override
  String get nearYouNearHere => 'Près de votre position';

  @override
  String get nearYouNearLastMap =>
      'Près du dernier endroit consulté sur la carte';

  @override
  String get nearYouNearLastRun => 'Près du départ de votre dernière course';

  @override
  String get nearYouKindClub => 'Club';

  @override
  String get nearYouKindRace => 'Épreuve';

  @override
  String get nearYouKindParkCourse => 'Parcours de parc';

  @override
  String get nearYouKindRoute => 'Itinéraire';

  @override
  String get nearYouChange => 'Modifier';

  @override
  String get nearYouAskBody =>
      'Découvrez les courses, clubs, épreuves et parcours près de vous. Votre position sert à la recherche et n\'est pas enregistrée.';

  @override
  String get nearYouUseLocation => 'Utiliser ma position';

  @override
  String get nearYouTypePlace => 'Saisir un lieu';

  @override
  String get nearYouPlaceHint => 'Ville ou commune';

  @override
  String get nearYouPlaceNotFound => 'Lieu introuvable.';

  @override
  String get nearYouLocationUnavailable =>
      'Impossible d\'obtenir votre position.';

  @override
  String get nearYouRunAnyTime => 'à courir quand vous voulez';

  @override
  String get nearYouError =>
      'Impossible de charger ce qui se trouve près de vous.';

  @override
  String get nearYouFallbackBody =>
      'Rien près de vous pour l\'instant. Voici ce que vous pouvez rejoindre où que vous soyez.';

  @override
  String get nearYouStartClub => 'Créer un club';

  @override
  String glanceCoursesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count parcours près de vous',
      one: '1 parcours près de vous',
      zero: 'Aucun parcours près de vous',
    );
    return '$_temp0';
  }

  @override
  String glanceCoursesWithin(String distance) {
    return 'Départs à moins de $distance, le plus proche d\'abord';
  }

  @override
  String get glanceCoursesNoneHint =>
      'Explorer, dans le menu, propose des parcours plus loin';

  @override
  String glanceCourseAway(String distance) {
    return 'à $distance';
  }

  @override
  String glanceCourseYourBest(String time) {
    return 'Votre meilleur temps : $time';
  }

  @override
  String get glanceCourseMarkersShow => 'Afficher les repères des parcours';

  @override
  String get glanceCourseMarkersOn =>
      'Activé : les départs des parcours s\'affichent sur cette carte';

  @override
  String get glanceCourseMarkersOff =>
      'Désactivé : seule votre position s\'affiche';

  @override
  String get glanceOpenInExplore => 'Ouvrir dans Explorer';

  @override
  String get glanceOpenInExploreHint =>
      'Parcours, itinéraires et courses plus loin';

  @override
  String get glanceMapMenu => 'Plus d\'actions sur la carte';

  @override
  String get groupRunUnverified => 'Non vérifié';

  @override
  String groupRunHostedBy(String name) {
    return 'Organisé par $name';
  }

  @override
  String get groupRunOpenRun => 'Voir la sortie';

  @override
  String get groupRunPostCta => 'Publier une sortie de groupe';

  @override
  String get groupRunPostTitle => 'Publier une sortie de groupe';

  @override
  String get groupRunPostIntro =>
      'Pour une sortie que vous menez en dehors de tout club. Les coureurs proches la voient dans « Près de vous » et sur la carte.';

  @override
  String get groupRunNameLabel => 'Nom';

  @override
  String get groupRunNamePlaceholder => '5 km du mardi soir';

  @override
  String get groupRunDayLabel => 'Jour';

  @override
  String get groupRunDayPlaceholder => 'Choisissez un jour';

  @override
  String get groupRunTimeLabel => 'Heure';

  @override
  String get groupRunCadenceLabel => 'Fréquence';

  @override
  String get groupRunCadenceWeekly => 'Chaque semaine';

  @override
  String get groupRunCadenceBiweekly => 'Toutes les 2 semaines';

  @override
  String get groupRunCadenceOnce => 'Une seule fois';

  @override
  String groupRunDistanceLabel(String unit) {
    return 'Distance ($unit)';
  }

  @override
  String groupRunPaceLabel(String unit) {
    return 'Allure (par $unit)';
  }

  @override
  String get groupRunPaceMinutes => 'Minutes d\'allure';

  @override
  String get groupRunPaceSeconds => 'Secondes d\'allure';

  @override
  String get groupRunEffortHint =>
      'Les deux sont facultatifs. Ils aident chacun à choisir une sortie à son niveau.';

  @override
  String get groupRunPlaceLabel => 'Point de rendez-vous';

  @override
  String get groupRunPlacePlaceholder => 'Fontaine à l\'entrée du parc';

  @override
  String get groupRunPlaceFind => 'Trouver sur la carte';

  @override
  String get groupRunPlaceNotFound =>
      'Lieu introuvable. Touchez la carte pour placer le repère.';

  @override
  String get groupRunPlaceUnavailable =>
      'La recherche de lieux ne fonctionne pas pour le moment. Réessayez ou touchez la carte pour placer le repère.';

  @override
  String get groupRunPinHint =>
      'Touchez la carte à l\'endroit du rendez-vous pour placer le repère, puis faites-le glisser pour l\'ajuster.';

  @override
  String get groupRunMeetPublicHint =>
      'Tout le monde peut voir ce point de rendez-vous, connecté ou non.';

  @override
  String get groupRunPublicPlaceAck => 'C\'est un lieu public, pas un domicile';

  @override
  String groupRunPublicNote(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n sorties publiées',
      one: '$n sortie publiée',
    );
    return 'Votre sortie apparaît comme « Non vérifié », avec votre nom comme organisateur, et tout le monde peut la signaler. Vous pouvez avoir $_temp0 à la fois.';
  }

  @override
  String get groupRunPost => 'Publier';

  @override
  String get groupRunPosting => 'Publication…';

  @override
  String get groupRunSave => 'Enregistrer';

  @override
  String get groupRunSaving => 'Enregistrement…';

  @override
  String get groupRunProblemTitle => 'Donnez un nom à la sortie.';

  @override
  String get groupRunProblemWeekday => 'Choisissez un jour.';

  @override
  String get groupRunProblemTime => 'Choisissez une heure.';

  @override
  String get groupRunProblemPlace =>
      'Indiquez le point de rendez-vous, en 80 caractères au plus.';

  @override
  String get groupRunProblemPin =>
      'Placez le repère sur la carte à l\'endroit du rendez-vous.';

  @override
  String get groupRunProblemDistance =>
      'Saisissez une distance supérieure à 0, ou laissez le champ vide.';

  @override
  String get groupRunProblemPace =>
      'Saisissez l\'allure en minutes et secondes entières (0 à 59), ou laissez-la vide.';

  @override
  String get groupRunErrorDisabled =>
      'La publication de sorties de groupe n\'est pas encore ouverte.';

  @override
  String get groupRunDisabledBody =>
      'En attendant, trouvez un club près de vous.';

  @override
  String get groupRunErrorAck =>
      'Confirmez que le point de rendez-vous est un lieu public, pas un domicile.';

  @override
  String groupRunErrorLimit(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n sorties publiées',
      one: '$n sortie publiée',
    );
    return 'Vous avez déjà $_temp0, le maximum. Supprimez-en une pour en publier une autre.';
  }

  @override
  String get groupRunErrorStaysPublic =>
      'Une sortie de groupe publiée reste publique.';

  @override
  String get groupRunErrorPlaceRequired =>
      'Une sortie de groupe publiée doit garder son point de rendez-vous.';

  @override
  String get groupRunErrorDisplayName =>
      'Définissez d\'abord un nom d\'affichage dans les Réglages. Il apparaît comme organisateur de la sortie.';

  @override
  String get groupRunErrorInvalid =>
      'Un champ du formulaire n\'est pas valide. Vérifiez-les et réessayez.';

  @override
  String get groupRunPostFailed => 'Impossible de publier la sortie.';

  @override
  String get groupRunSaveFailed => 'Impossible d\'enregistrer la sortie.';

  @override
  String get groupRunPostedByRunner =>
      'Publiée par un coureur, pas par un club';

  @override
  String get groupRunMeetPublicNote =>
      'L\'organisateur a rendu ce point de rendez-vous public';

  @override
  String get groupRunDetailsLabel => 'Quand et quelle distance';

  @override
  String get groupRunEnded => 'Cette sortie n\'a plus de date à venir.';

  @override
  String get groupRunRsvpHeading => 'Qui vient';

  @override
  String groupRunGoingCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n participants',
      one: '$n participant',
    );
    return '$_temp0';
  }

  @override
  String get groupRunImGoing => 'Je viens';

  @override
  String get groupRunSignInToGo =>
      'Connectez-vous pour indiquer que vous venez';

  @override
  String get groupRunEdit => 'Modifier la sortie';

  @override
  String get groupRunDelete => 'Supprimer la sortie';

  @override
  String get groupRunDeleteTitle => 'Supprimer cette sortie ?';

  @override
  String groupRunDeleteBody(String title) {
    return '« $title » et toutes les réponses sont supprimées définitivement. Cette action est irréversible.';
  }

  @override
  String get groupRunDeleted => 'Sortie supprimée.';

  @override
  String get groupRunDeleteFailed => 'Impossible de supprimer la sortie.';

  @override
  String get groupRunDeleteHasPayments =>
      'Cette sortie a reçu des paiements, elle ne peut donc pas être supprimée : ses données de paiement sont conservées.';

  @override
  String get groupRunSaved => 'Sortie mise à jour.';

  @override
  String get groupRunBackHome => 'Aller à l\'accueil';

  @override
  String get groupRunClubsNudge =>
      'Vous menez une sortie qui n\'est pas un club ?';

  @override
  String get groupRunPinTapHint =>
      'Touchez la carte à l\'endroit du rendez-vous pour placer le repère. Touchez ailleurs pour le déplacer.';

  @override
  String get groupRunUsePin => 'Utiliser ce repère';

  @override
  String get groupRunPinSet => 'Repère placé sur la carte';

  @override
  String get clubLogoAdd => 'Ajouter un logo';

  @override
  String get clubLogoChange => 'Changer le logo';

  @override
  String get clubLogoRemove => 'Supprimer le logo';

  @override
  String get clubLogoCropTitle => 'Ajuster le logo du club';

  @override
  String get clubLogoSaved => 'Logo du club mis à jour.';

  @override
  String get clubLogoRemoved => 'Logo du club supprimé.';

  @override
  String clubLogoFailed(Object error) {
    return 'Impossible de mettre à jour le logo du club : $error';
  }

  @override
  String get clubLogoRemoveTitle => 'Supprimer le logo du club ?';

  @override
  String get clubLogoRemoveConfirm =>
      'Le club affichera son initiale jusqu\'à ce que vous envoyiez un nouveau logo.';

  @override
  String ttsSlightLeftIn(String distance) {
    return 'Dans $distance, serrez à gauche';
  }

  @override
  String ttsSlightRightIn(String distance) {
    return 'Dans $distance, serrez à droite';
  }

  @override
  String ttsUturnIn(String distance) {
    return 'Dans $distance, faites demi-tour';
  }

  @override
  String ttsTurnThenLeft(String first) {
    return '$first, puis à gauche';
  }

  @override
  String ttsTurnThenRight(String first) {
    return '$first, puis à droite';
  }

  @override
  String ttsTurnThenSlightLeft(String first) {
    return '$first, puis serrez à gauche';
  }

  @override
  String ttsTurnThenSlightRight(String first) {
    return '$first, puis serrez à droite';
  }

  @override
  String ttsTurnThenUturn(String first) {
    return '$first, puis faites demi-tour';
  }

  @override
  String ttsOffRouteAhead(String distance) {
    return 'Hors itinéraire. L\'itinéraire est à $distance devant vous.';
  }

  @override
  String ttsOffRouteLeft(String distance) {
    return 'Hors itinéraire. L\'itinéraire est à $distance sur votre gauche.';
  }

  @override
  String ttsOffRouteRight(String distance) {
    return 'Hors itinéraire. L\'itinéraire est à $distance sur votre droite.';
  }

  @override
  String ttsOffRouteBehind(String distance) {
    return 'Hors itinéraire. L\'itinéraire est à $distance derrière vous.';
  }

  @override
  String ttsOffRouteAway(String distance) {
    return 'Hors itinéraire. L\'itinéraire est à $distance.';
  }

  @override
  String get ttsBackOnRoute => 'De retour sur l\'itinéraire';

  @override
  String get ttsBackOnCourse => 'De retour sur le parcours';

  @override
  String get ttsRouteComplete => 'Itinéraire terminé';

  @override
  String ttsRouteLapComplete(int lap) {
    return 'Tour $lap terminé';
  }

  @override
  String runNextTurnBack(String distance) {
    return '$distance pour revenir';
  }

  @override
  String runRouteToRoute(String distance) {
    return '$distance jusqu\'au parcours';
  }

  @override
  String runRouteThenRemaining(String distance) {
    return 'puis $distance restant';
  }

  @override
  String runRouteRemainingApprox(String distance) {
    return 'Environ $distance restant';
  }

  @override
  String runRouteLapRemaining(int lap, String distance) {
    return 'Tour $lap, $distance restant';
  }

  @override
  String runRouteLapRemainingApprox(int lap, String distance) {
    return 'Tour $lap, environ $distance restant';
  }

  @override
  String get runRouteOnHold => 'En attente : GPS faible';

  @override
  String get runResumedRouteLost =>
      'Course reprise. Le parcours suivi n\'a pas pu être restauré : il n\'y a pas de guidage.';

  @override
  String eventCourseRuns(String course) {
    return 'Parcours : $course';
  }

  @override
  String eventCourseDistance(String distance) {
    return 'Distance du parcours : $distance';
  }

  @override
  String get eventCourseClosed =>
      'Ce parcours est fermé en ce moment. Consultez la page du parcours avant de partir.';

  @override
  String eventCourseSeasonalReopens(String date) {
    return 'Ce parcours est en fermeture saisonnière. Réouverture le $date.';
  }

  @override
  String get eventCourseSeasonal =>
      'Ce parcours est en fermeture saisonnière en ce moment.';

  @override
  String get parksGroupRunsCourseTitle => 'Sorties de groupe sur ce parcours';

  @override
  String get parksGroupRunsParkTitle => 'Sorties de groupe dans ce parc';

  @override
  String parksGroupRunsHostedBy(String name) {
    return 'Organisé par $name';
  }

  @override
  String parksGroupRunsPostedBy(String name) {
    return 'Publié par $name';
  }

  @override
  String parksGroupRunsOnCourse(String course) {
    return 'Parcours : $course';
  }

  @override
  String parksGroupRunsShowMore(int count) {
    return 'Afficher $count de plus';
  }

  @override
  String get parksGroupRunsCapped =>
      'Il peut y avoir plus de sorties de groupe que cette liste ne peut en afficher.';

  @override
  String get eventCourseTimesTitle =>
      'Temps sur le parcours lors de cette sortie';

  @override
  String get eventCourseTimesLoading => 'Chargement des temps du parcours…';

  @override
  String get eventCourseTimesEmpty =>
      'Aucun temps sur le parcours pour cette sortie pour l\'instant. Un temps s\'affiche ici quand une personne inscrite court le parcours pendant la sortie.';

  @override
  String get eventCourseTimesFailed =>
      'Impossible de charger les temps du parcours.';

  @override
  String get eventGoingCheckFailed =>
      'Impossible de vérifier si vous participez à cette sortie.';

  @override
  String get eventCoursePickerLabel => 'Se court sur un parcours de parc';

  @override
  String get eventCoursePickerSearchPlaceholder =>
      'Rechercher par nom de parcours ou de parc';

  @override
  String get eventCoursePickerHint =>
      'Saisissez au moins deux lettres pour trouver un parcours de parc ouvert. Le parcours est lié à l\'événement : ses fermetures et les règles du parc s\'affichent avec lui.';

  @override
  String get eventCoursePickerSearching => 'Recherche…';

  @override
  String get eventCoursePickerNoMatches =>
      'Aucun parcours de parc ouvert ne correspond.';

  @override
  String get eventCoursePickerSearchFailed =>
      'Impossible de rechercher les parcours de parc. Vérifiez votre connexion et réessayez.';

  @override
  String get eventCoursePickerLoading => 'Chargement du parcours…';

  @override
  String get eventCoursePickerLinkedUnreadable =>
      'Cet événement indique un parcours de parc qui ne peut pas être affiché pour le moment.';

  @override
  String get eventCoursePickerClear => 'Retirer le parcours';

  @override
  String eventCoursePickerDistanceHint(String distance) {
    return 'Laissez la distance vide et l\'annonce affichera les $distance du parcours.';
  }

  @override
  String get eventCoursePickerNotLive =>
      'Ce parcours n\'est pas ouvert aux coureurs pour le moment et ne peut donc pas être lié. Choisissez-en un autre ou retirez-le.';

  @override
  String get eventCoursePickerNotLiveSummary =>
      'L\'événement n\'a pas été enregistré : le parcours de parc choisi n\'est pas ouvert aux coureurs pour le moment.';

  @override
  String get eventCoursePickerClosedNow =>
      'Ce parcours est fermé pour le moment. L\'événement reste lié à lui, et aucun temps de parcours n\'est pris en compte tant qu\'il est fermé.';

  @override
  String get sessionCheckinTitle => 'Bilan';

  @override
  String sessionCheckinLastTime(int score) {
    return 'La dernière fois : $score';
  }

  @override
  String get sessionCheckinStart => 'Commencer';

  @override
  String get sessionCheckinSkip => 'Passer';

  @override
  String sessionCheckinScoreSemantics(int score) {
    return '$score sur 10';
  }

  @override
  String get eventEditTitle => 'Modifier l\'événement';

  @override
  String get eventEditSave => 'Enregistrer les modifications';

  @override
  String get eventEditUpdated => 'Événement mis à jour';

  @override
  String get eventEditCategoryChangeTitle => 'Changer le type d\'événement ?';

  @override
  String get eventEditCategoryChangeWarning =>
      'L\'itinéraire, la distance, l\'allure cible et les réglages de départ sont effacés. Les résultats de course déjà enregistrés sont conservés, mais la page d\'un cours ou d\'une rencontre ne les affiche pas, ni le contrôle de course. Ils réapparaissent si vous rétablissez le type d\'origine. Continuer ?';

  @override
  String get eventEditCategoryChangeConfirm => 'Changer le type';

  @override
  String courseClaimLine(String course, String time) {
    return 'Vous avez aussi couru $course en $time';
  }

  @override
  String get courseClaimAdd => 'Ajouter au classement';

  @override
  String get courseClaimAdding => 'Ajout de votre temps au classement';

  @override
  String courseClaimAdded(String course) {
    return '$course : votre temps est au classement.';
  }

  @override
  String courseClaimAddedOffBoard(String course) {
    return 'Ajouté, mais votre temps sur $course ne compte pas pour le classement.';
  }

  @override
  String get courseClaimNotOnBoard => 'Pas au classement';

  @override
  String get courseClaimPrivateNote =>
      'Vous seul voyez ce temps. Il ne compte pas pour votre meilleur temps, vos parcs terminés ni vos distinctions tant que vous ne l\'ajoutez pas au classement.';

  @override
  String get courseClaimChecking =>
      'Votre temps est en cours de vérification pour le classement. Cela peut prendre quelques minutes.';

  @override
  String get courseClaimCheckSlow =>
      'Cela prend du temps. Rouvrez cette course plus tard pour voir si votre temps est au classement.';

  @override
  String get courseClaimCheckedAfterUpload =>
      'Votre temps sera vérifié pour le classement une fois cette course envoyée.';

  @override
  String get courseClaimFailed =>
      'Impossible d\'ajouter votre temps au classement. Réessayez.';

  @override
  String get courseClaimRefused =>
      'Ce temps ne peut plus être ajouté au classement.';

  @override
  String get courseClaimClosed =>
      'Ce parcours est fermé, son classement n\'accepte plus de nouveaux temps.';

  @override
  String get connectedAppsHeading => 'Applications connectées';

  @override
  String get connectedAppsDescription =>
      'Les applications que vous avez autorisées à accéder à votre entraînement, comme un assistant IA. En retirer une coupe son accès immédiatement.';

  @override
  String get connectedAppsLoading => 'Chargement des applications connectées';

  @override
  String get connectedAppsLoadFailed =>
      'Impossible de charger vos applications connectées.';

  @override
  String get connectedAppsRetry => 'Réessayer';

  @override
  String get connectedAppsEmpty =>
      'Aucune application connectée. Quand vous en connectez une, comme un assistant IA, elle apparaît ici.';

  @override
  String connectedAppsGrantedOn(String date) {
    return 'Connectée le $date';
  }

  @override
  String get connectedAppsRevoke => 'Retirer l\'accès';

  @override
  String connectedAppsRevokeTitle(String name) {
    return 'Retirer l\'accès de $name ?';
  }

  @override
  String connectedAppsRevokeMessage(String name) {
    return '$name perd l\'accès à votre entraînement dès maintenant. Pour l\'utiliser à nouveau, reconnectez-le depuis $name.';
  }

  @override
  String get connectedAppsRevokeFailed =>
      'Impossible de retirer l\'accès. Veuillez réessayer.';

  @override
  String connectedAppsRevoked(String name) {
    return '$name n\'a plus accès.';
  }

  @override
  String get planAppChangeTitle => 'Modifications par des apps connectées';

  @override
  String planAppChangeMadeWith(String app) {
    return 'Fait avec $app';
  }

  @override
  String get planAppChangeUnknownApp => 'une app connectée';

  @override
  String planAppChangeDraftTitle(String app) {
    return 'Pas encore enregistrée : une modification de $app';
  }

  @override
  String planAppChangeDraftHint(String app) {
    return 'Rien n\'a bougé dans votre plan. Acceptez-la dans votre conversation avec $app pour l\'enregistrer, ou abandonnez-la.';
  }

  @override
  String get planAppChangeDiscard => 'Abandonner';

  @override
  String get planAppChangeDiscardConfirmTitle =>
      'Abandonner cette modification ?';

  @override
  String get planAppChangeDiscardConfirmMessage =>
      'Elle ne pourra plus être enregistrée. Pour la retrouver, redemandez la modification.';

  @override
  String get planAppChangeDiscardedToast => 'Modification abandonnée';

  @override
  String planAppChangeDiscardFailed(String error) {
    return 'Impossible d\'abandonner la modification : $error';
  }

  @override
  String get planAppChangeUndo => 'Annuler';

  @override
  String planAppChangeUndoConfirmTitle(String app) {
    return 'Annuler la modification faite avec $app ?';
  }

  @override
  String get planAppChangeUndoConfirmMessage =>
      'Les séances modifiées redeviennent ce qu\'elles étaient avant.';

  @override
  String get planAppChangeUndoneToast =>
      'Modification annulée. Votre plan est revenu à son état précédent.';

  @override
  String planAppChangeUndoneAt(String when) {
    return 'Annulée le $when';
  }

  @override
  String planAppChangeUndoFailed(String error) {
    return 'Impossible d\'annuler la modification : $error';
  }

  @override
  String planAppChangeUndoRefusedDone(String date) {
    return 'Impossible d\'annuler : la séance du $date a été faite depuis.';
  }

  @override
  String planAppChangeUndoRefusedChanged(String date) {
    return 'Impossible d\'annuler : la séance du $date a été modifiée de nouveau depuis.';
  }

  @override
  String get planAppChangeUndoRefusedGoal =>
      'Impossible d\'annuler : le temps visé du plan a été modifié de nouveau depuis.';

  @override
  String get planAppChangeUndoRefusedRemoved =>
      'Impossible d\'annuler : une de ses séances a été supprimée depuis.';

  @override
  String get planAppChangeUndoRefusedDayTaken =>
      'Impossible d\'annuler : un jour qu\'elle utilisait a maintenant une autre séance.';

  @override
  String get planAppChangeUndoRefusedSteps =>
      'Impossible d\'annuler à l\'identique : les anciennes étapes d\'une séance ne sont plus acceptées. Rien n\'a été modifié.';

  @override
  String get planAppChangeUndoRefusedAlready =>
      'Cette modification a déjà été annulée.';

  @override
  String get planAppChangeUndoRefusedGone =>
      'Cette modification est introuvable.';

  @override
  String get planAppChangeADay => 'jour concerné';

  @override
  String get planAppChangeLoadFailed =>
      'Impossible de charger les modifications faites à ce plan par des apps connectées.';

  @override
  String planAppChangeLineGoal(String from, String to) {
    return 'Temps visé : $from → $to';
  }

  @override
  String get planAppChangeLineGoalPaces =>
      'Les allures des séances à venir s\'y adaptent.';

  @override
  String get planAppChangeGoalNone => 'aucun';

  @override
  String planAppChangeRaceGoal(String time) {
    return 'Temps visé $time';
  }

  @override
  String planAppChangeRacePriority(String priority) {
    return 'Priorité $priority';
  }

  @override
  String planAppChangeLineAdded(String line) {
    return 'Ajoutée : $line';
  }

  @override
  String planAppChangeLineSkipped(String line) {
    return 'Ignorée : $line';
  }

  @override
  String planAppChangeLineUnskipped(String line) {
    return 'Rétablie : $line';
  }

  @override
  String planAppChangeLineMoved(String from, String to) {
    return 'Déplacée : $from → $to';
  }

  @override
  String planAppChangeLineChanged(String from, String to) {
    return 'Modifiée : $from → $to';
  }

  @override
  String get planDraftsTitle => 'Plans en attente de démarrage';

  @override
  String get planDraftUntitled => 'Plan sans titre';

  @override
  String planDraftWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count semaines',
      one: '1 semaine',
    );
    return '$_temp0';
  }

  @override
  String planDraftStarts(String date) {
    return 'Commence le $date';
  }

  @override
  String get planDraftStart => 'Démarrer le plan';

  @override
  String get planDraftStartTitle => 'Démarrer ce plan ?';

  @override
  String get planDraftStartBody =>
      'Il devient votre plan, avec ses séances dans Aujourd\'hui et sur votre montre.';

  @override
  String get planDraftStartReasons => 'Le démarrer revient à accepter ceci :';

  @override
  String planDraftReasonWeekLoad(int week) {
    return 'La semaine $week est une forte hausse par rapport à vos sorties récentes.';
  }

  @override
  String planDraftReasonHardDays(String first, String second) {
    return 'Séances difficiles consécutives : $first et $second.';
  }

  @override
  String get planDraftReasonHistory =>
      'Trop peu de sorties pour vérifier la charge.';

  @override
  String planDraftReasonNearRace(String date) {
    return 'Plus de course juste avant votre épreuve du $date.';
  }

  @override
  String planDraftReasonRaceDropped(String date) {
    return 'Votre épreuve du $date est retirée.';
  }

  @override
  String planDraftReasonRaceMoved(String from, String to) {
    return 'Votre épreuve passe du $from au $to.';
  }

  @override
  String planDraftReasonReplaces(String name) {
    return 'Il remplace votre plan « $name ».';
  }

  @override
  String planDraftReasonTrims(String name, String date) {
    return 'Votre plan « $name » se termine plutôt le $date.';
  }

  @override
  String get planDraftReasonOther =>
      'Une autre vérification demande votre accord.';

  @override
  String get planDraftStarted => 'Plan démarré.';

  @override
  String get planDraftSentToCoach =>
      'Envoyé à votre coach, dont il remplacerait le plan.';

  @override
  String get planDraftStartFailed =>
      'Impossible de démarrer le plan. Veuillez réessayer.';

  @override
  String get planDraftRefusedExpired =>
      'Ce brouillon a expiré. Redemandez le plan.';

  @override
  String get planDraftRefusedGone => 'Ce brouillon n\'est plus ouvert.';

  @override
  String get planDraftRefusedPlanChanged =>
      'Vos plans ont changé depuis ce brouillon. Redemandez le plan.';

  @override
  String get planDraftRefusedRegraded =>
      'Vérifié à nouveau, ce plan doit être modifié avant de démarrer.';

  @override
  String get planDraftRefusedNeedsYes =>
      'Ce plan demande d\'abord votre accord. Rouvrez-le et démarrez-le.';

  @override
  String get planDraftDiscardTitle => 'Abandonner ce brouillon de plan ?';

  @override
  String get planDraftDiscardMessage =>
      'Il ne pourra plus être démarré. Votre plan actuel reste tel quel.';

  @override
  String get planDraftDiscarded => 'Brouillon de plan abandonné.';

  @override
  String get planDraftSentToCoachHint =>
      'Il a été envoyé à votre coach, car il remplace un plan qu\'il vous a donné. Vous pouvez le démarrer vous-même à la place ; votre coach n\'en sera pas prévenu.';

  @override
  String get planDraftStartMyself => 'Le démarrer moi-même';

  @override
  String get planDraftStartMyselfHint =>
      'Votre coach ne sera pas prévenu que vous l\'avez démarré.';

  @override
  String connectedAppsLevelTitle(String name) {
    return 'Ce que $name a le droit de modifier';
  }

  @override
  String get connectedAppsLevelRead => 'Lecture seule';

  @override
  String get connectedAppsLevelReadHint =>
      'Elle peut consulter votre entraînement, mais ne rien modifier.';

  @override
  String get connectedAppsLevelAdd => 'Ajouter des éléments';

  @override
  String get connectedAppsLevelAddHint =>
      'Elle peut faire ce qui figure sous « Elle peut modifier », et annuler ce qu\'elle a ajouté.';

  @override
  String get connectedAppsLevelEdit => 'Ajouter, modifier et supprimer';

  @override
  String get connectedAppsLevelEditHint =>
      'Tout ce qui précède. Elle peut aussi modifier et supprimer ce que vous avez saisi vous-même, mais uniquement quand Threkir l\'active. Pour la plupart des modifications, Threkir vous demande alors d\'abord votre accord, et toujours avant de mettre fin à un plan, car cela ne peut pas être annulé. Quelques-unes se font tout de suite, comme retirer une paire de chaussures ou renommer un itinéraire enregistré, et vous pouvez les annuler.';

  @override
  String connectedAppsLevelEditConfirmTitle(String name) {
    return 'Autoriser $name à modifier et supprimer ?';
  }

  @override
  String connectedAppsLevelEditConfirmBody(String name) {
    return '$name pourra modifier et supprimer les courses, séances, repas et autres éléments que vous avez saisis vous-même, mais uniquement quand Threkir l\'active. Pour la plupart des modifications, Threkir vous demande alors d\'abord votre accord, et ce que l\'application supprime peut être restauré pendant 28 jours. Quelques modifications se font tout de suite. Vous pouvez annuler celles-ci : retirer une paire de chaussures ou un vélo, indiquer la paire de chaussures ou le vélo utilisé pour une course, renommer un itinéraire enregistré, y associer une course. Mettre fin à un plan ne peut pas être annulé, donc Threkir vous demande toujours d\'abord votre accord : votre plan ne prend fin que si vous dites oui.';
  }

  @override
  String get connectedAppsLevelEditConfirm => 'Autoriser';

  @override
  String connectedAppsLevelSaved(String name, String level) {
    return '$name est maintenant sur « $level ».';
  }

  @override
  String get connectedAppsLevelFailed =>
      'Impossible d\'enregistrer ce choix. Veuillez réessayer.';

  @override
  String connectedAppsLevelReconnect(String name) {
    return 'Pour choisir « Ajouter, modifier et supprimer », reconnectez-la d\'abord depuis $name.';
  }

  @override
  String get connectedAppsLevelSaving => 'Enregistrement…';

  @override
  String connectedAppsLevelMixed(String name) {
    return 'Vos connexions à $name ont des réglages différents. Choisissez-en un pour l\'appliquer à toutes.';
  }

  @override
  String connectedAppsLevelPartial(String name) {
    return 'Enregistré pour une partie seulement de vos connexions à $name. Veuillez réessayer.';
  }

  @override
  String connectedAppsRevokePartial(String name) {
    return 'Certaines de vos connexions à $name ont encore accès. Veuillez réessayer.';
  }

  @override
  String connectedAppsConnections(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Connectée depuis $count endroits.',
      one: 'Connectée depuis $count endroit.',
    );
    return '$_temp0 Chaque application ou ordinateur depuis lequel vous vous connectez s\'identifie séparément ; retirer l\'accès les déconnecte tous.';
  }

  @override
  String get connectedAppsLevelUnknown => 'Inconnu. Touchez pour choisir.';

  @override
  String get connectedAppsLevelsLoadFailed =>
      'Impossible de charger ce que chaque application a le droit de modifier.';

  @override
  String connectedAppsOlderPage(String name) {
    return 'Cette application a été connectée avant que Threkir n\'ajoute une partie de ce qui figure ci-dessous. Elle peut donc voir et modifier moins de choses. Pour lui donner le reste, reconnectez-la depuis $name.';
  }

  @override
  String connectedAppsRunNotesTitle(String name) {
    return '$name peut lire les titres et les notes de vos courses';
  }

  @override
  String get connectedAppsRunNotesHint =>
      'Vos notes peuvent contenir des informations de santé, comme une blessure ou la façon dont vous vous sentiez.';

  @override
  String connectedAppsRunNotesMixed(String name) {
    return 'Seules certaines de vos connexions à $name peuvent les lire. Désactivez ou activez ce réglage pour l\'appliquer à toutes.';
  }

  @override
  String get connectedAppsRunNotesUnavailable => 'Indisponible pour le moment.';

  @override
  String get connectedAppsRunNotesLoadFailed =>
      'Impossible de charger quelles applications peuvent lire les titres et les notes de vos courses.';

  @override
  String connectedAppsRunNotesOn(String name) {
    return '$name peut maintenant lire les titres et les notes de vos courses.';
  }

  @override
  String connectedAppsRunNotesOff(String name) {
    return '$name ne peut plus lire les titres et les notes de vos courses.';
  }

  @override
  String get connectedAppsAccessHeading =>
      'Ce que les applications connectées peuvent voir et modifier';

  @override
  String get connectedAppsCanHeading => 'Elle peut voir';

  @override
  String get connectedAppsCanRuns =>
      'Le résumé de vos courses : date, type d\'activité, distance, temps, allure, temps en mouvement et allure en mouvement, dénivelé, temps intermédiaires par kilomètre et par mile, tours, si vous avez saisi la course à la main et si vous avez terminé';

  @override
  String get connectedAppsCanWeekly => 'Vos totaux hebdomadaires';

  @override
  String get connectedAppsCanPlan =>
      'Votre plan d\'entraînement : les séances passées et à venir avec leurs étapes et leurs notes, la façon dont chacune a été réalisée, et si le plan vient de vous, d\'un coach ou d\'un modèle. Une note qui mentionne la fréquence cardiaque n\'est pas transmise';

  @override
  String get connectedAppsCanRaces => 'Vos épreuves';

  @override
  String get connectedAppsCanRecords => 'Vos records personnels';

  @override
  String get connectedAppsCanGoals =>
      'Vos objectifs : votre objectif de distance hebdomadaire, vos autres objectifs de course, ainsi que l\'épreuve visée et le temps visé de votre plan d\'entraînement en cours';

  @override
  String get connectedAppsCanSessions => 'Vos séances guidées';

  @override
  String get connectedAppsCanGym =>
      'Vos séances de musculation (exercices, séries, répétitions et charges) et vos routines de musculation';

  @override
  String get connectedAppsCanSessionCheckin =>
      'Uniquement si vous avez donné votre consentement aux données de santé : la note de ressenti (de 0 à 10) donnée avant une séance guidée, avec sa question';

  @override
  String get connectedAppsCanFoodLog =>
      'Uniquement si vous avez donné votre consentement aux données de santé : votre journal alimentaire (les aliments, calories et nutriments de chaque repas, et les totaux de chaque jour), l\'eau que vous avez notée chaque jour et vos objectifs nutritionnels quotidiens avec ce qu\'il en reste. Votre poids, votre taille, votre âge et votre sexe ne sont pas transmis, mais votre objectif de protéines dépend de votre poids';

  @override
  String get connectedAppsChangeHeading => 'Elle peut modifier';

  @override
  String get connectedAppsChangeSessionPlans =>
      'Uniquement quand Threkir l\'active : vos propres plans de séance, qu\'elle peut créer, modifier et supprimer. Les plans de club restent inchangés.';

  @override
  String get connectedAppsChangeGymRoutines =>
      'Uniquement quand Threkir l\'active : créer des routines de musculation avec leurs exercices, séries, répétitions et charges, et supprimer celles qu\'elle a créées.';

  @override
  String get connectedAppsChangeFoodLog =>
      'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : ajouter des entrées à votre journal alimentaire (aliment, repas, heure, calories et nutriments). Elle peut modifier ou supprimer celles qu\'elle a ajoutées elle-même au cours des 30 derniers jours.';

  @override
  String get connectedAppsChangeFoodOwn =>
      'Uniquement quand Threkir l\'active, seulement si vous avez donné votre consentement aux données de santé, et seulement pour une app que vous autorisez à modifier et supprimer : demander à modifier ou supprimer une entrée du journal alimentaire que vous avez saisie vous-même. Rien ne change tant que vous ne l\'avez pas approuvé.';

  @override
  String get connectedAppsChangeTraining =>
      'Uniquement quand Threkir l\'active : votre entraînement, où elle peut enregistrer une course que vous lui dites avoir faite (sans GPS ni fréquence cardiaque) et modifier vos séances prévues : les déplacer, les changer, en ajouter ou les ignorer. Elle peut aussi préparer un tout nouveau plan, qui ne démarre que lorsque vous le lancez vous-même dans l\'app. Une modification peut être annulée tant que la séance n\'a pas été faite ou modifiée à nouveau et, si le plan vient de votre coach, elle lui est d\'abord envoyée, sauf si vous en décidez autrement. Elle peut retirer une course qu\'elle a enregistrée si vous ne l\'avez pas modifiée depuis. Une course qu\'elle enregistre prend votre visibilité par défaut des nouvelles courses : si elle est publique, tout le monde peut la voir et vos abonnés sont prévenus.';

  @override
  String get connectedAppsChangeGoals =>
      'Uniquement quand Threkir l\'active, et seulement après votre accord : votre objectif de distance hebdomadaire et vos autres objectifs de course, qu\'elle peut définir, modifier ou supprimer. Chaque modification peut être annulée. L\'épreuve visée et le temps visé de votre plan ne changent que par le plan.';

  @override
  String get connectedAppsCannotHeading => 'Elle ne peut ni voir ni faire';

  @override
  String get connectedAppsCannotTracks =>
      'Vos traces GPS ou les lieux où vous avez couru';

  @override
  String get connectedAppsCannotHeartRate => 'Votre fréquence cardiaque';

  @override
  String get connectedAppsCannotHealth =>
      'Les courses importées de Strava ou de Garmin, ou toute donnée d\'Apple Santé ou de Santé Connect, sauf combien ont été écartées d\'une semaine, d\'une journée ou d\'une vérification du plan, si l\'une d\'elles est plus rapide qu\'un record affiché, quelles séances prévues l\'une d\'elles a accomplies et si l\'une d\'elles chevauche une course qu\'elle tente d\'enregistrer';

  @override
  String get connectedAppsCannotChange =>
      'Modifier, ajouter ou supprimer quoi que ce soit d\'autre que ce qui figure sous « Elle peut modifier »';

  @override
  String runNearbyCourseStart(String distance) {
    return 'Départ à $distance';
  }

  @override
  String get runNearbyCourseRun => 'Courir';

  @override
  String runNearbyCourseA11y(String name, String distance) {
    return 'Courir $name. Le départ est à $distance.';
  }

  @override
  String runGroupRunCourseA11y(String name, String event) {
    return 'Courir $name, le parcours de $event, la sortie de groupe à laquelle vous participez.';
  }

  @override
  String runCourseOffersA11y(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count parcours',
      one: '$count parcours',
    );
    return '$_temp0 au choix. Choisissez-en un à courir.';
  }

  @override
  String get runCourseOffersTitle => 'Choisissez un parcours';

  @override
  String runNearbyCoursesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count parcours',
      one: '$count parcours',
    );
    return '$_temp0';
  }

  @override
  String runNearbyCoursesA11y(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count parcours commencent ici',
      one: '$count parcours commence ici',
    );
    return '$_temp0. Choisissez-en un à courir.';
  }

  @override
  String get runNearbyCoursesTitle => 'Parcours au départ d\'ici';

  @override
  String get sessionWaitsForStart => 'Attend Démarrer';

  @override
  String get sessionRunsOn => 'S\'enchaîne tout seul';

  @override
  String get sessionCheckinFirst => 'Bilan au départ';

  @override
  String sessionRoundCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n tours',
      one: '$n tour',
    );
    return '$_temp0';
  }

  @override
  String sessionMetaRest(int seconds) {
    return '$seconds s de repos entre les mouvements';
  }

  @override
  String sessionMetaRoundRest(int seconds) {
    return '$seconds s entre les tours';
  }

  @override
  String sessionBlockNumber(int n) {
    return 'Bloc $n';
  }

  @override
  String sessionAmountSeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String sessionAmountReps(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n répét.',
      one: '$n répét.',
    );
    return '$_temp0';
  }

  @override
  String sessionAmountEachSide(String amount) {
    return '$amount par côté';
  }

  @override
  String sessionRepeatBlock(int rounds, int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      rounds,
      locale: localeName,
      other: 'Répéter $rounds fois',
      one: 'Répéter $rounds fois',
    );
    return '$_temp0, avec $seconds s de repos entre chaque';
  }

  @override
  String sessionRepeatBlockNoRest(int rounds) {
    String _temp0 = intl.Intl.pluralLogic(
      rounds,
      locale: localeName,
      other: 'Répéter $rounds fois',
      one: 'Répéter $rounds fois',
    );
    return '$_temp0';
  }

  @override
  String sessionRepeatTimes(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fois',
      one: '$n fois',
    );
    return '$_temp0';
  }

  @override
  String sessionRepeatTimesRest(int n, int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fois',
      one: '$n fois',
    );
    return '$_temp0, $seconds s de repos';
  }

  @override
  String get sessionRepeatAlternate => 'gauche puis droite à chaque fois';

  @override
  String get sessionRepeatHalfway => 'toutes à gauche, puis toutes à droite';

  @override
  String sessionBlockMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get sessionPublic => 'Public';

  @override
  String get sessionPrivate => 'Privé';

  @override
  String sessionRunMovementCount(int index, int total) {
    return 'Mouvement $index sur $total';
  }

  @override
  String sessionRunProgressSemantics(
    int index,
    int total,
    int done,
    int skipped,
  ) {
    return 'Mouvement $index sur $total. Terminés : $done. Passés : $skipped.';
  }

  @override
  String sessionRunPartialSemantics(int n) {
    return 'Faits en partie : $n.';
  }

  @override
  String sessionRunSummarySemantics(int done, int skipped, int left) {
    return 'Terminés : $done. Passés : $skipped. Non atteints : $left.';
  }

  @override
  String get sessionRunReady => 'Quand vous voulez';

  @override
  String get sessionRunPaused => 'En pause';

  @override
  String get sessionRunHold => 'Tenez';

  @override
  String get sessionRunHalfway => 'Moitié';

  @override
  String get sessionRunLeftSide => 'Côté gauche';

  @override
  String get sessionRunRightSide => 'Côté droit';

  @override
  String sessionRunThen(String step) {
    return 'Puis : $step';
  }

  @override
  String get sessionRunNextLabel => 'Ensuite';

  @override
  String get sessionRunSummary => 'Résumé de la séance';

  @override
  String sessionRunSecondsUnit(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'secondes',
      one: 'seconde',
      zero: 'seconde',
    );
    return '$_temp0';
  }

  @override
  String sessionRunRepsUnit(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'répétitions',
      one: 'répétition',
      zero: 'répétition',
    );
    return '$_temp0';
  }

  @override
  String get sessionRunRestartHint =>
      'Le reprendre depuis le compte à rebours.';

  @override
  String get sessionRunBackHint => 'Refaire l\'étape précédente.';

  @override
  String get sessionRunEndHint =>
      'Enregistrer, s\'arrêter pour l\'instant ou abandonner.';

  @override
  String get sessionRunReviewAndSave => 'Vérifier et enregistrer';

  @override
  String get sessionRunKeepGoing => 'Continuer';

  @override
  String get sessionRunDoNow => 'Faire maintenant';

  @override
  String get sessionRunFinishIt => 'Terminer';

  @override
  String get sessionRunBackToSummary => 'Revenir au résumé';

  @override
  String get sessionRunBackToSummaryHint =>
      'Ce que vous avez fait est conservé.';

  @override
  String get sessionRunStopForNow => 'S\'arrêter pour l\'instant';

  @override
  String get sessionRunStopBody =>
      '« S\'arrêter pour l\'instant » garde ce que vous avez fait et l\'endroit où vous en êtes sur ce téléphone pendant 12 heures, sauf si vous commencez une autre séance ou vous déconnectez.';

  @override
  String get sessionRunStopFailed =>
      'Impossible de garder sur ce téléphone l\'endroit où vous en êtes : la séance est donc toujours ouverte.';

  @override
  String get sessionRunNothingDone =>
      'Rien n\'est encore fait, il n\'y a donc rien à enregistrer.';

  @override
  String get sessionRunStatusDone => 'Fait';

  @override
  String get sessionRunStatusPartial => 'Fait en partie';

  @override
  String get sessionRunStatusEarly => 'Arrêté plus tôt';

  @override
  String get sessionRunStatusSkipped => 'Passé';

  @override
  String get sessionRunStatusLeft => 'Non atteint';

  @override
  String get sessionRunActiveTime => 'Temps actif';

  @override
  String sessionRunOfPlanned(String actual, String planned) {
    return '$actual sur $planned prévus';
  }

  @override
  String get sessionRunCheckinBefore => 'Bilan avant de commencer';

  @override
  String sessionRunSecondsOf(int actual, int planned) {
    return '$actual / $planned s';
  }

  @override
  String get sessionRunSave => 'Enregistrer la séance';

  @override
  String get gymRoutineDeleteFailed => 'Impossible de supprimer cette routine.';

  @override
  String get gymDraftRoutineChangedTitle =>
      'Cette routine a changé depuis que vous avez commencé';

  @override
  String get gymDraftRoutineChangedBody =>
      'Si vous repreniez, ces séries se retrouveraient sous les mauvais exercices. Enregistrez-les telles quelles, puis relancez la routine.';

  @override
  String get gymDraftRoutineGone =>
      'La routine de cette séance n\'est plus disponible, vous ne pouvez donc pas la reprendre. Enregistrez la séance telle quelle pour garder vos séries, ou abandonnez-la.';

  @override
  String get gymDraftRoutineUnread =>
      'La routine de cette séance n\'est pas sur ce téléphone et n\'a pas pu être vérifiée, vous ne pouvez donc pas encore la reprendre. Tirez vers le bas pour réessayer, ou enregistrez la séance telle quelle pour garder vos séries.';

  @override
  String get connectedAppsCanRunNotes =>
      'Uniquement quand Threkir l\'active, et seulement pour une app que vous choisissez : les titres et les notes de vos courses. C\'est désactivé pour chaque app tant que vous ne l\'activez pas pour elle, au moment de la connecter ou plus tard dans les Réglages. Les notes peuvent contenir des informations de santé, comme une blessure ou votre ressenti. Un titre ou une note qui mentionne la fréquence cardiaque n\'est pas transmis';

  @override
  String get connectedAppsCanMore =>
      'Uniquement quand Threkir l\'active : vos chaussures et vélos, le nom et la distance de vos itinéraires enregistrés (jamais la carte), vos badges, séries et défis, ainsi que vos unités, le premier jour de votre semaine et votre activité par défaut';

  @override
  String get connectedAppsCanMoreHealth =>
      'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : vos scores d\'état de forme et de charge d\'entraînement (pas votre fréquence cardiaque), ainsi que vos repas enregistrés, vos recettes et votre plan nutritionnel';

  @override
  String get connectedAppsChangeGymWorkouts =>
      'Uniquement quand Threkir l\'active : enregistrer une séance de musculation que vous lui dites avoir faite, avec ses exercices, séries, répétitions, charges, effort et temps, ou une séance guidée que vous avez terminée. Elle peut retirer une séance qu\'elle a enregistrée si vous ne l\'avez pas modifiée depuis. Ce qu\'elle enregistre reste privé tant que vous ne le partagez pas.';

  @override
  String get connectedAppsChangeBodyWeight =>
      'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : enregistrer un poids que vous lui indiquez. Les poids déjà présents dans votre compte ne sont pas transmis.';

  @override
  String get connectedAppsChangeWater =>
      'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : ajouter l\'eau que vous lui dites avoir bue.';

  @override
  String get connectedAppsChangeSavedMeals =>
      'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : noter un de vos repas enregistrés ou une de vos recettes.';

  @override
  String get connectedAppsChangeNutritionPlan =>
      'Uniquement quand Threkir l\'active, et seulement si vous avez donné votre consentement aux données de santé : créer un plan nutritionnel.';

  @override
  String get connectedAppsChangePlanUpkeep =>
      'Uniquement quand Threkir l\'active : marquer une séance prévue comme faite ou non faite ; mettre un plan en pause, le reprendre ou le renommer ; et ajouter ou modifier une épreuve et son temps visé. Elle ne peut pas supprimer un plan, et elle ne peut y mettre fin que si vous l\'approuvez.';

  @override
  String get connectedAppsChangeGear =>
      'Uniquement quand Threkir l\'active : ajouter une paire de chaussures ou un vélo dont vous lui parlez.';

  @override
  String get connectedAppsChangeAskInChat =>
      'Uniquement quand Threkir l\'active : quand une app demande à modifier quelque chose, Threkir peut vous poser sa question directement dans la conversation. Seule votre propre réponse compte comme un oui. Vous pouvez l\'approuver dans la conversation ou dans Threkir.';

  @override
  String get connectedAppsCannotEditOwn =>
      'Modifier ou supprimer les courses, séances de musculation, routines, séances guidées terminées et repas que vous avez saisis vous-même, ni modifier vos chaussures, vélos, itinéraires enregistrés, eau notée, repas enregistrés, recettes ou réglages. Uniquement quand Threkir l\'active, vous pouvez choisir de l\'autoriser pour une app à la fois, au moment de la connecter ou plus tard dans les Réglages ; aucune app ne l\'obtient d\'elle-même. Pour la plupart des modifications, Threkir vous demande alors d\'abord votre accord, et ce que l\'app supprime peut être restauré pendant 28 jours. Quelques modifications se font tout de suite. Vous pouvez annuler celles-ci : retirer une paire de chaussures ou un vélo, indiquer la paire de chaussures ou le vélo utilisé pour une course, renommer un itinéraire enregistré, y associer une course. Mettre fin à un plan ne peut pas être annulé, donc Threkir vous demande toujours d\'abord votre accord : votre plan ne prend fin que si vous dites oui.';

  @override
  String get runDetailAlreadyInAccountTitle => 'Déjà dans votre compte';

  @override
  String get runDetailAlreadyInAccountBody =>
      'Votre compte a déjà cette course depuis une autre source. La copie sur ce téléphone contient une carte, un itinéraire, des notes ou des modifications que l\'autre n\'a peut-être pas : elle a donc été gardée ici sans être téléversée. Supprimez cette copie, ou supprimez l\'autre course et touchez Réessayer pour téléverser celle-ci.';

  @override
  String get runDetailOtherCopyDeletedTitle =>
      'Une autre copie a été supprimée';

  @override
  String get runDetailOtherCopyDeletedBody =>
      'Vous avez supprimé une autre copie de cette course, et elle est encore dans « Supprimés récemment ». Tant qu\'elle y est, votre compte ne peut pas accepter cette copie : elle a donc été gardée sur ce téléphone. Pour téléverser cette copie, supprimez l\'autre définitivement, puis touchez Réessayer ici. Pour utiliser plutôt l\'autre, restaurez-la et supprimez cette copie.';

  @override
  String get runDetailOtherCopyDeletedOpen => 'Ouvrir « Supprimés récemment »';

  @override
  String get runDetailDeletedElsewhereTitle =>
      'Supprimée sur un autre appareil';

  @override
  String get runDetailDeletedElsewhereUnread =>
      'Impossible de vérifier l\'enregistrement de cette course. Rien n\'a changé. Connectez-vous à Internet et touchez à nouveau « Garder cette course ».';

  @override
  String get runDetailDeletedElsewhereMapGone =>
      'La course sera enregistrée à nouveau, mais sa carte a été supprimée et ne peut pas être récupérée.';

  @override
  String get runDetailDeletedElsewhereHrGone =>
      'La course sera enregistrée à nouveau, mais son graphique de fréquence cardiaque a été supprimé et ne peut pas être récupéré.';

  @override
  String get runDetailDeletedElsewhereDeleteBody =>
      'La course est retirée de ce téléphone. Si elle a été restaurée dans votre compte, elle y est aussi supprimée, mais seulement si vous êtes en ligne.';

  @override
  String get historyDeleteElsewhereBody =>
      'Cette action est irréversible. Les courses déjà supprimées sur un autre appareil sont retirées de ce téléphone. Si l\'une d\'elles a été restaurée dans votre compte, elle y est aussi supprimée, mais seulement si vous êtes en ligne.';

  @override
  String get runDetailDeletedElsewhereTooLate =>
      'Cette course a déjà été supprimée et ne peut plus être gardée.';

  @override
  String get runDetailDeletedOnStrava =>
      'Cette course a été supprimée sur Strava, elle ne peut donc pas être gardée ici.';

  @override
  String get runDetailDeletedElsewhereBody =>
      'Ce téléphone a gardé la course, car une modification faite ici n\'était pas encore enregistrée. Gardez-la pour l\'enregistrer à nouveau dans votre compte.';

  @override
  String get runDetailDeletedElsewhereKeep => 'Garder cette course';

  @override
  String historyDeletedElsewhere(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count courses ont été supprimées sur un autre appareil, mais contiennent des modifications faites ici. Ouvrez chacune d\'elles pour la garder ou la supprimer.',
      one:
          '$count course a été supprimée sur un autre appareil, mais contient une modification faite ici. Ouvrez-la pour la garder ou la supprimer.',
    );
    return '$_temp0';
  }

  @override
  String get routeBuilderLoopPreferenceLabel => 'Rues à privilégier';

  @override
  String get routeBuilderLoopPreferenceNone => 'Aucune préférence';

  @override
  String get routeBuilderLoopPreferenceQuiet => 'Routes plus calmes';

  @override
  String get routeBuilderLoopPreferenceScenic => 'Pittoresque';

  @override
  String get routeBuilderLoopPreferenceCulDeSac => 'Impasses';

  @override
  String get routeBuilderLoopPreferenceQuietStrict => 'Rues calmes uniquement';

  @override
  String get routeBuilderAllowStreetLabel =>
      'Autoriser une rue plus fréquentée';

  @override
  String get routeBuilderAllowStreetHint =>
      'Indiquez jusqu\'à trois rues plus fréquentées que la boucle peut emprunter.';

  @override
  String get routeBuilderAllowStreetField => 'Nom de la rue';

  @override
  String get routeBuilderAllowStreetAdd => 'Autoriser';

  @override
  String routeBuilderAllowStreetRemove(String street) {
    return 'Ne plus autoriser $street';
  }

  @override
  String get routeBuilderLoopPreferenceNotApplied =>
      'Votre préférence de rues n\'a pas pu être prise en compte. Cette boucle a été créée sur votre téléphone sans elle.';

  @override
  String get routeBuilderLoopPreferenceNotFollowed =>
      'Aucune boucle ici ne suit votre préférence de rues, celle-ci non plus.';

  @override
  String get routeBuilderLoopProUpsell =>
      'Les boucles tracées sur le vrai réseau routier sont un avantage Pro — celle-ci vient du générateur intégré.';

  @override
  String get routeBuilderLoopStrictStartNotQuiet =>
      'Il n\'y a pas de rue calme à ce départ, cette boucle peut donc longer des axes fréquentés.';

  @override
  String get routeBuilderLoopStrictCrossingCap =>
      'Toutes les boucles calmes à partir d\'ici traversent trop d\'axes fréquentés, cette boucle peut donc en longer.';

  @override
  String get routeBuilderLoopStrictDistance =>
      'Aucune boucle calme à partir d\'ici n\'approche cette distance, cette boucle peut donc longer des axes fréquentés.';

  @override
  String get routeBuilderLoopStrictUnavailable =>
      'Les rues calmes n\'ont pas pu être vérifiées, cette boucle peut donc longer des axes fréquentés.';

  @override
  String routeBuilderLoopCrossings(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Cette boucle traverse $count axes fréquentés.',
      one: 'Cette boucle traverse 1 axe fréquenté.',
      zero: 'Cette boucle ne traverse aucun axe fréquenté.',
    );
    return '$_temp0';
  }

  @override
  String get routeBuilderLoopCrossingsUnknown =>
      'Cette boucle reste sur des rues calmes. Ses traversées d\'axes fréquentés ne sont pas connues.';

  @override
  String routeBuilderLoopCrossingLine(String road, String control) {
    return '$road : $control';
  }

  @override
  String get routeBuilderLoopCrossingUnnamedRoad => 'Route sans nom';

  @override
  String get routeBuilderLoopCrossingSignal => 'feu de signalisation';

  @override
  String get routeBuilderLoopCrossingStop => 'panneau stop';

  @override
  String get routeBuilderLoopCrossingMarked => 'passage piéton marqué';

  @override
  String get routeBuilderLoopCrossingNoneMapped =>
      'ni feu, ni panneau stop, ni passage marqué sur la carte';

  @override
  String routeBuilderLoopLengthMissed(String target, String distance) {
    return 'Les rues d\'ici ne permettent pas une boucle de $target, celle-ci fait donc $distance.';
  }

  @override
  String routeBuilderLoopTryLonger(String distance) {
    return 'Essayer une boucle plus longue ($distance)';
  }

  @override
  String get routeBuilderLoopKeep => 'Garder cette boucle';

  @override
  String get routeBuilderCancelGenerating => 'Annuler la génération…';

  @override
  String get routeBuilderGenerateStopped =>
      'Génération arrêtée, car vous avez modifié vos choix. Relancez-la pour obtenir un nouvel itinéraire.';

  @override
  String routeBuilderLoopFailed(String target) {
    return 'Impossible de générer une boucle de $target ici. Vérifiez votre connexion. Si elle fonctionne, essayez une distance plus grande, ou déplacez le départ vers une zone au réseau routier plus dense.';
  }

  @override
  String get routeBuilderLoopMoveMap =>
      'Déplacez la carte jusqu\'à ce que son centre soit là où vous voulez partir, puis créez une nouvelle boucle.';

  @override
  String routeBuilderLoopDeadEnds(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Cette boucle va jusqu\'au bout de $count impasses et revient.',
      one: 'Cette boucle va jusqu\'au bout d\'une impasse et revient.',
    );
    return '$_temp0';
  }

  @override
  String routeBuilderLoopRunTwice(String distance) {
    return 'Vous parcourez $distance de rues deux fois.';
  }

  @override
  String routeBuilderLoopAllowedUsed(String streets) {
    return 'Emprunte des rues que vous avez autorisées : $streets';
  }

  @override
  String routeBuilderLoopAllowedNotFound(String streets) {
    return 'Sans résultat près de ce départ : $streets';
  }

  @override
  String get routeBuilderLoopAllowedUnreported =>
      'Les rues que vous avez autorisées n\'ont pas pu être prises en compte.';

  @override
  String get routeBuilderLoopAllowedNotNeeded =>
      'Cette boucle n\'a pas eu besoin des rues que vous avez autorisées.';

  @override
  String routeBuilderLoopQuietReach(String distance) {
    return 'Environ $distance de rues calmes sont accessibles depuis ce départ.';
  }

  @override
  String routeBuilderLoopQuietReachAtLeast(String distance) {
    return 'Au moins $distance de rues calmes sont accessibles depuis ce départ.';
  }

  @override
  String get routeBuilderLoopTryOtherStart => 'Essayer un autre départ';

  @override
  String routeBuilderLoopUseShorter(String distance) {
    return 'Utiliser la boucle calme ($distance)';
  }

  @override
  String get routeBuilderLoopPadded =>
      'Cette boucle fait des allers-retours dans des impasses pour atteindre la distance.';

  @override
  String get routeBuilderLoopShorterPadded =>
      'La boucle plus courte fait des allers-retours dans des impasses pour atteindre sa distance.';

  @override
  String get exerciseDemoHowTo => 'Comment faire';

  @override
  String get exerciseDemoSetup => 'Mise en place';

  @override
  String get exerciseDemoSteps => 'Étapes';

  @override
  String get exerciseDemoFeel => 'Vous devriez sentir';

  @override
  String get exerciseDemoAvoid => 'À éviter';

  @override
  String get exerciseDemoEasier => 'Plus facile';

  @override
  String get exerciseDemoSides => 'Côtés';

  @override
  String get exerciseDemoNotReviewed =>
      'Pas encore vérifié par une personne qualifiée';
}
