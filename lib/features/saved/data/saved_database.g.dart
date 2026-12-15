// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'saved_database.dart';

// ignore_for_file: type=lint
class $SavedItemsTable extends SavedItems
    with TableInfo<$SavedItemsTable, SavedItem> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SavedItemsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _sha256Meta = const VerificationMeta('sha256');
  @override
  late final GeneratedColumn<String> sha256 = GeneratedColumn<String>(
      'sha256', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: true,
      defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'));
  static const VerificationMeta _pageUrlMeta =
      const VerificationMeta('pageUrl');
  @override
  late final GeneratedColumn<String> pageUrl = GeneratedColumn<String>(
      'page_url', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
      'source', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _mediaUrlMeta =
      const VerificationMeta('mediaUrl');
  @override
  late final GeneratedColumn<String> mediaUrl = GeneratedColumn<String>(
      'media_url', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: true,
      defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'));
  static const VerificationMeta _isOnlineReferenceMeta =
      const VerificationMeta('isOnlineReference');
  @override
  late final GeneratedColumn<bool> isOnlineReference = GeneratedColumn<bool>(
      'is_online_reference', aliasedName, true,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints: GeneratedColumn.constraintIsAlways(
          'CHECK ("is_online_reference" IN (0, 1))'));
  static const VerificationMeta _onlineImageUrlMeta =
      const VerificationMeta('onlineImageUrl');
  @override
  late final GeneratedColumn<String> onlineImageUrl = GeneratedColumn<String>(
      'online_image_url', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _onlinePreviewUrlMeta =
      const VerificationMeta('onlinePreviewUrl');
  @override
  late final GeneratedColumn<String> onlinePreviewUrl = GeneratedColumn<String>(
      'online_preview_url', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _authorNameMeta =
      const VerificationMeta('authorName');
  @override
  late final GeneratedColumn<String> authorName = GeneratedColumn<String>(
      'author_name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
      'kind', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _ratingMeta = const VerificationMeta('rating');
  @override
  late final GeneratedColumn<String> rating = GeneratedColumn<String>(
      'rating', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _isR18ConfirmedMeta =
      const VerificationMeta('isR18Confirmed');
  @override
  late final GeneratedColumn<bool> isR18Confirmed = GeneratedColumn<bool>(
      'is_r18_confirmed', aliasedName, true,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints: GeneratedColumn.constraintIsAlways(
          'CHECK ("is_r18_confirmed" IN (0, 1))'));
  static const VerificationMeta _widthMeta = const VerificationMeta('width');
  @override
  late final GeneratedColumn<int> width = GeneratedColumn<int>(
      'width', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _heightMeta = const VerificationMeta('height');
  @override
  late final GeneratedColumn<int> height = GeneratedColumn<int>(
      'height', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _durationSecondsMeta =
      const VerificationMeta('durationSeconds');
  @override
  late final GeneratedColumn<int> durationSeconds = GeneratedColumn<int>(
      'duration_seconds', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _pageCountMeta =
      const VerificationMeta('pageCount');
  @override
  late final GeneratedColumn<int> pageCount = GeneratedColumn<int>(
      'page_count', aliasedName, true,
      type: DriftSqlType.int, requiredDuringInsert: false);
  static const VerificationMeta _tagsMeta = const VerificationMeta('tags');
  @override
  late final GeneratedColumn<String> tags = GeneratedColumn<String>(
      'tags', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _savedAtMeta =
      const VerificationMeta('savedAt');
  @override
  late final GeneratedColumn<DateTime> savedAt = GeneratedColumn<DateTime>(
      'saved_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  static const VerificationMeta _deletedAtMeta =
      const VerificationMeta('deletedAt');
  @override
  late final GeneratedColumn<DateTime> deletedAt = GeneratedColumn<DateTime>(
      'deleted_at', aliasedName, true,
      type: DriftSqlType.dateTime, requiredDuringInsert: false);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        sha256,
        pageUrl,
        source,
        mediaUrl,
        isOnlineReference,
        onlineImageUrl,
        onlinePreviewUrl,
        authorName,
        kind,
        rating,
        isR18Confirmed,
        width,
        height,
        durationSeconds,
        pageCount,
        tags,
        savedAt,
        deletedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'saved_items';
  @override
  VerificationContext validateIntegrity(Insertable<SavedItem> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('sha256')) {
      context.handle(_sha256Meta,
          sha256.isAcceptableOrUnknown(data['sha256']!, _sha256Meta));
    } else if (isInserting) {
      context.missing(_sha256Meta);
    }
    if (data.containsKey('page_url')) {
      context.handle(_pageUrlMeta,
          pageUrl.isAcceptableOrUnknown(data['page_url']!, _pageUrlMeta));
    } else if (isInserting) {
      context.missing(_pageUrlMeta);
    }
    if (data.containsKey('source')) {
      context.handle(_sourceMeta,
          source.isAcceptableOrUnknown(data['source']!, _sourceMeta));
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    if (data.containsKey('media_url')) {
      context.handle(_mediaUrlMeta,
          mediaUrl.isAcceptableOrUnknown(data['media_url']!, _mediaUrlMeta));
    } else if (isInserting) {
      context.missing(_mediaUrlMeta);
    }
    if (data.containsKey('is_online_reference')) {
      context.handle(
          _isOnlineReferenceMeta,
          isOnlineReference.isAcceptableOrUnknown(
              data['is_online_reference']!, _isOnlineReferenceMeta));
    }
    if (data.containsKey('online_image_url')) {
      context.handle(
          _onlineImageUrlMeta,
          onlineImageUrl.isAcceptableOrUnknown(
              data['online_image_url']!, _onlineImageUrlMeta));
    }
    if (data.containsKey('online_preview_url')) {
      context.handle(
          _onlinePreviewUrlMeta,
          onlinePreviewUrl.isAcceptableOrUnknown(
              data['online_preview_url']!, _onlinePreviewUrlMeta));
    }
    if (data.containsKey('author_name')) {
      context.handle(
          _authorNameMeta,
          authorName.isAcceptableOrUnknown(
              data['author_name']!, _authorNameMeta));
    } else if (isInserting) {
      context.missing(_authorNameMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
          _kindMeta, kind.isAcceptableOrUnknown(data['kind']!, _kindMeta));
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('rating')) {
      context.handle(_ratingMeta,
          rating.isAcceptableOrUnknown(data['rating']!, _ratingMeta));
    } else if (isInserting) {
      context.missing(_ratingMeta);
    }
    if (data.containsKey('is_r18_confirmed')) {
      context.handle(
          _isR18ConfirmedMeta,
          isR18Confirmed.isAcceptableOrUnknown(
              data['is_r18_confirmed']!, _isR18ConfirmedMeta));
    }
    if (data.containsKey('width')) {
      context.handle(
          _widthMeta, width.isAcceptableOrUnknown(data['width']!, _widthMeta));
    }
    if (data.containsKey('height')) {
      context.handle(_heightMeta,
          height.isAcceptableOrUnknown(data['height']!, _heightMeta));
    }
    if (data.containsKey('duration_seconds')) {
      context.handle(
          _durationSecondsMeta,
          durationSeconds.isAcceptableOrUnknown(
              data['duration_seconds']!, _durationSecondsMeta));
    }
    if (data.containsKey('page_count')) {
      context.handle(_pageCountMeta,
          pageCount.isAcceptableOrUnknown(data['page_count']!, _pageCountMeta));
    }
    if (data.containsKey('tags')) {
      context.handle(
          _tagsMeta, tags.isAcceptableOrUnknown(data['tags']!, _tagsMeta));
    } else if (isInserting) {
      context.missing(_tagsMeta);
    }
    if (data.containsKey('saved_at')) {
      context.handle(_savedAtMeta,
          savedAt.isAcceptableOrUnknown(data['saved_at']!, _savedAtMeta));
    } else if (isInserting) {
      context.missing(_savedAtMeta);
    }
    if (data.containsKey('deleted_at')) {
      context.handle(_deletedAtMeta,
          deletedAt.isAcceptableOrUnknown(data['deleted_at']!, _deletedAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SavedItem map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SavedItem(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      sha256: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}sha256'])!,
      pageUrl: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}page_url'])!,
      source: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}source'])!,
      mediaUrl: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}media_url'])!,
      isOnlineReference: attachedDatabase.typeMapping.read(
          DriftSqlType.bool, data['${effectivePrefix}is_online_reference']),
      onlineImageUrl: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}online_image_url']),
      onlinePreviewUrl: attachedDatabase.typeMapping.read(
          DriftSqlType.string, data['${effectivePrefix}online_preview_url']),
      authorName: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}author_name'])!,
      kind: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}kind'])!,
      rating: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}rating'])!,
      isR18Confirmed: attachedDatabase.typeMapping
          .read(DriftSqlType.bool, data['${effectivePrefix}is_r18_confirmed']),
      width: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}width']),
      height: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}height']),
      durationSeconds: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}duration_seconds']),
      pageCount: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}page_count']),
      tags: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}tags'])!,
      savedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}saved_at'])!,
      deletedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}deleted_at']),
    );
  }

  @override
  $SavedItemsTable createAlias(String alias) {
    return $SavedItemsTable(attachedDatabase, alias);
  }
}

class SavedItem extends DataClass implements Insertable<SavedItem> {
  final int id;

  /// 本地文件内容的 SHA-256，或在线引用的独立身份摘要。
  final String sha256;

  /// 原帖或原作品的网页地址。同一作品可能有多张图，所以这一列不唯一。
  final String pageUrl;

  /// 来源（SourceId 的名字），例如 bluesky、deviantArt、danbooru、sakugabooru、browser。
  final String source;

  /// 原始文件地址；仅在线收藏使用不会发请求的内部引用地址。
  final String mediaUrl;

  /// true 仅表示在线收藏，不关联收藏原始文件；旧记录为 null。
  final bool? isOnlineReference;
  final String? onlineImageUrl;
  final String? onlinePreviewUrl;
  final String authorName;

  /// 图片或视频（MediaKind 的名字）。
  final String kind;

  /// 分级（ContentRating 的名字）。
  final String rating;

  /// 仅 R-18 的单作品分级证据；null 表示旧版本未记录证据。
  final bool? isR18Confirmed;
  final int? width;
  final int? height;

  /// 视频时长（秒）；仅当来源或播放记录提供正数时长时保存。
  final int? durationSeconds;

  /// 多图作品的总页数（如 Pixiv 多图）；单图或未知时为 null。
  final int? pageCount;

  /// 标签，以 JSON 数组的形式保存。
  final String tags;
  final DateTime savedAt;

  /// 软删除时间。不为空表示在回收站中。
  final DateTime? deletedAt;
  const SavedItem(
      {required this.id,
      required this.sha256,
      required this.pageUrl,
      required this.source,
      required this.mediaUrl,
      this.isOnlineReference,
      this.onlineImageUrl,
      this.onlinePreviewUrl,
      required this.authorName,
      required this.kind,
      required this.rating,
      this.isR18Confirmed,
      this.width,
      this.height,
      this.durationSeconds,
      this.pageCount,
      required this.tags,
      required this.savedAt,
      this.deletedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['sha256'] = Variable<String>(sha256);
    map['page_url'] = Variable<String>(pageUrl);
    map['source'] = Variable<String>(source);
    map['media_url'] = Variable<String>(mediaUrl);
    if (!nullToAbsent || isOnlineReference != null) {
      map['is_online_reference'] = Variable<bool>(isOnlineReference);
    }
    if (!nullToAbsent || onlineImageUrl != null) {
      map['online_image_url'] = Variable<String>(onlineImageUrl);
    }
    if (!nullToAbsent || onlinePreviewUrl != null) {
      map['online_preview_url'] = Variable<String>(onlinePreviewUrl);
    }
    map['author_name'] = Variable<String>(authorName);
    map['kind'] = Variable<String>(kind);
    map['rating'] = Variable<String>(rating);
    if (!nullToAbsent || isR18Confirmed != null) {
      map['is_r18_confirmed'] = Variable<bool>(isR18Confirmed);
    }
    if (!nullToAbsent || width != null) {
      map['width'] = Variable<int>(width);
    }
    if (!nullToAbsent || height != null) {
      map['height'] = Variable<int>(height);
    }
    if (!nullToAbsent || durationSeconds != null) {
      map['duration_seconds'] = Variable<int>(durationSeconds);
    }
    if (!nullToAbsent || pageCount != null) {
      map['page_count'] = Variable<int>(pageCount);
    }
    map['tags'] = Variable<String>(tags);
    map['saved_at'] = Variable<DateTime>(savedAt);
    if (!nullToAbsent || deletedAt != null) {
      map['deleted_at'] = Variable<DateTime>(deletedAt);
    }
    return map;
  }

  SavedItemsCompanion toCompanion(bool nullToAbsent) {
    return SavedItemsCompanion(
      id: Value(id),
      sha256: Value(sha256),
      pageUrl: Value(pageUrl),
      source: Value(source),
      mediaUrl: Value(mediaUrl),
      isOnlineReference: isOnlineReference == null && nullToAbsent
          ? const Value.absent()
          : Value(isOnlineReference),
      onlineImageUrl: onlineImageUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(onlineImageUrl),
      onlinePreviewUrl: onlinePreviewUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(onlinePreviewUrl),
      authorName: Value(authorName),
      kind: Value(kind),
      rating: Value(rating),
      isR18Confirmed: isR18Confirmed == null && nullToAbsent
          ? const Value.absent()
          : Value(isR18Confirmed),
      width:
          width == null && nullToAbsent ? const Value.absent() : Value(width),
      height:
          height == null && nullToAbsent ? const Value.absent() : Value(height),
      durationSeconds: durationSeconds == null && nullToAbsent
          ? const Value.absent()
          : Value(durationSeconds),
      pageCount: pageCount == null && nullToAbsent
          ? const Value.absent()
          : Value(pageCount),
      tags: Value(tags),
      savedAt: Value(savedAt),
      deletedAt: deletedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(deletedAt),
    );
  }

  factory SavedItem.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SavedItem(
      id: serializer.fromJson<int>(json['id']),
      sha256: serializer.fromJson<String>(json['sha256']),
      pageUrl: serializer.fromJson<String>(json['pageUrl']),
      source: serializer.fromJson<String>(json['source']),
      mediaUrl: serializer.fromJson<String>(json['mediaUrl']),
      isOnlineReference: serializer.fromJson<bool?>(json['isOnlineReference']),
      onlineImageUrl: serializer.fromJson<String?>(json['onlineImageUrl']),
      onlinePreviewUrl: serializer.fromJson<String?>(json['onlinePreviewUrl']),
      authorName: serializer.fromJson<String>(json['authorName']),
      kind: serializer.fromJson<String>(json['kind']),
      rating: serializer.fromJson<String>(json['rating']),
      isR18Confirmed: serializer.fromJson<bool?>(json['isR18Confirmed']),
      width: serializer.fromJson<int?>(json['width']),
      height: serializer.fromJson<int?>(json['height']),
      durationSeconds: serializer.fromJson<int?>(json['durationSeconds']),
      pageCount: serializer.fromJson<int?>(json['pageCount']),
      tags: serializer.fromJson<String>(json['tags']),
      savedAt: serializer.fromJson<DateTime>(json['savedAt']),
      deletedAt: serializer.fromJson<DateTime?>(json['deletedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'sha256': serializer.toJson<String>(sha256),
      'pageUrl': serializer.toJson<String>(pageUrl),
      'source': serializer.toJson<String>(source),
      'mediaUrl': serializer.toJson<String>(mediaUrl),
      'isOnlineReference': serializer.toJson<bool?>(isOnlineReference),
      'onlineImageUrl': serializer.toJson<String?>(onlineImageUrl),
      'onlinePreviewUrl': serializer.toJson<String?>(onlinePreviewUrl),
      'authorName': serializer.toJson<String>(authorName),
      'kind': serializer.toJson<String>(kind),
      'rating': serializer.toJson<String>(rating),
      'isR18Confirmed': serializer.toJson<bool?>(isR18Confirmed),
      'width': serializer.toJson<int?>(width),
      'height': serializer.toJson<int?>(height),
      'durationSeconds': serializer.toJson<int?>(durationSeconds),
      'pageCount': serializer.toJson<int?>(pageCount),
      'tags': serializer.toJson<String>(tags),
      'savedAt': serializer.toJson<DateTime>(savedAt),
      'deletedAt': serializer.toJson<DateTime?>(deletedAt),
    };
  }

  SavedItem copyWith(
          {int? id,
          String? sha256,
          String? pageUrl,
          String? source,
          String? mediaUrl,
          Value<bool?> isOnlineReference = const Value.absent(),
          Value<String?> onlineImageUrl = const Value.absent(),
          Value<String?> onlinePreviewUrl = const Value.absent(),
          String? authorName,
          String? kind,
          String? rating,
          Value<bool?> isR18Confirmed = const Value.absent(),
          Value<int?> width = const Value.absent(),
          Value<int?> height = const Value.absent(),
          Value<int?> durationSeconds = const Value.absent(),
          Value<int?> pageCount = const Value.absent(),
          String? tags,
          DateTime? savedAt,
          Value<DateTime?> deletedAt = const Value.absent()}) =>
      SavedItem(
        id: id ?? this.id,
        sha256: sha256 ?? this.sha256,
        pageUrl: pageUrl ?? this.pageUrl,
        source: source ?? this.source,
        mediaUrl: mediaUrl ?? this.mediaUrl,
        isOnlineReference: isOnlineReference.present
            ? isOnlineReference.value
            : this.isOnlineReference,
        onlineImageUrl:
            onlineImageUrl.present ? onlineImageUrl.value : this.onlineImageUrl,
        onlinePreviewUrl: onlinePreviewUrl.present
            ? onlinePreviewUrl.value
            : this.onlinePreviewUrl,
        authorName: authorName ?? this.authorName,
        kind: kind ?? this.kind,
        rating: rating ?? this.rating,
        isR18Confirmed:
            isR18Confirmed.present ? isR18Confirmed.value : this.isR18Confirmed,
        width: width.present ? width.value : this.width,
        height: height.present ? height.value : this.height,
        durationSeconds: durationSeconds.present
            ? durationSeconds.value
            : this.durationSeconds,
        pageCount: pageCount.present ? pageCount.value : this.pageCount,
        tags: tags ?? this.tags,
        savedAt: savedAt ?? this.savedAt,
        deletedAt: deletedAt.present ? deletedAt.value : this.deletedAt,
      );
  SavedItem copyWithCompanion(SavedItemsCompanion data) {
    return SavedItem(
      id: data.id.present ? data.id.value : this.id,
      sha256: data.sha256.present ? data.sha256.value : this.sha256,
      pageUrl: data.pageUrl.present ? data.pageUrl.value : this.pageUrl,
      source: data.source.present ? data.source.value : this.source,
      mediaUrl: data.mediaUrl.present ? data.mediaUrl.value : this.mediaUrl,
      isOnlineReference: data.isOnlineReference.present
          ? data.isOnlineReference.value
          : this.isOnlineReference,
      onlineImageUrl: data.onlineImageUrl.present
          ? data.onlineImageUrl.value
          : this.onlineImageUrl,
      onlinePreviewUrl: data.onlinePreviewUrl.present
          ? data.onlinePreviewUrl.value
          : this.onlinePreviewUrl,
      authorName:
          data.authorName.present ? data.authorName.value : this.authorName,
      kind: data.kind.present ? data.kind.value : this.kind,
      rating: data.rating.present ? data.rating.value : this.rating,
      isR18Confirmed: data.isR18Confirmed.present
          ? data.isR18Confirmed.value
          : this.isR18Confirmed,
      width: data.width.present ? data.width.value : this.width,
      height: data.height.present ? data.height.value : this.height,
      durationSeconds: data.durationSeconds.present
          ? data.durationSeconds.value
          : this.durationSeconds,
      pageCount: data.pageCount.present ? data.pageCount.value : this.pageCount,
      tags: data.tags.present ? data.tags.value : this.tags,
      savedAt: data.savedAt.present ? data.savedAt.value : this.savedAt,
      deletedAt: data.deletedAt.present ? data.deletedAt.value : this.deletedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SavedItem(')
          ..write('id: $id, ')
          ..write('sha256: $sha256, ')
          ..write('pageUrl: $pageUrl, ')
          ..write('source: $source, ')
          ..write('mediaUrl: $mediaUrl, ')
          ..write('isOnlineReference: $isOnlineReference, ')
          ..write('onlineImageUrl: $onlineImageUrl, ')
          ..write('onlinePreviewUrl: $onlinePreviewUrl, ')
          ..write('authorName: $authorName, ')
          ..write('kind: $kind, ')
          ..write('rating: $rating, ')
          ..write('isR18Confirmed: $isR18Confirmed, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('durationSeconds: $durationSeconds, ')
          ..write('pageCount: $pageCount, ')
          ..write('tags: $tags, ')
          ..write('savedAt: $savedAt, ')
          ..write('deletedAt: $deletedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id,
      sha256,
      pageUrl,
      source,
      mediaUrl,
      isOnlineReference,
      onlineImageUrl,
      onlinePreviewUrl,
      authorName,
      kind,
      rating,
      isR18Confirmed,
      width,
      height,
      durationSeconds,
      pageCount,
      tags,
      savedAt,
      deletedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SavedItem &&
          other.id == this.id &&
          other.sha256 == this.sha256 &&
          other.pageUrl == this.pageUrl &&
          other.source == this.source &&
          other.mediaUrl == this.mediaUrl &&
          other.isOnlineReference == this.isOnlineReference &&
          other.onlineImageUrl == this.onlineImageUrl &&
          other.onlinePreviewUrl == this.onlinePreviewUrl &&
          other.authorName == this.authorName &&
          other.kind == this.kind &&
          other.rating == this.rating &&
          other.isR18Confirmed == this.isR18Confirmed &&
          other.width == this.width &&
          other.height == this.height &&
          other.durationSeconds == this.durationSeconds &&
          other.pageCount == this.pageCount &&
          other.tags == this.tags &&
          other.savedAt == this.savedAt &&
          other.deletedAt == this.deletedAt);
}

class SavedItemsCompanion extends UpdateCompanion<SavedItem> {
  final Value<int> id;
  final Value<String> sha256;
  final Value<String> pageUrl;
  final Value<String> source;
  final Value<String> mediaUrl;
  final Value<bool?> isOnlineReference;
  final Value<String?> onlineImageUrl;
  final Value<String?> onlinePreviewUrl;
  final Value<String> authorName;
  final Value<String> kind;
  final Value<String> rating;
  final Value<bool?> isR18Confirmed;
  final Value<int?> width;
  final Value<int?> height;
  final Value<int?> durationSeconds;
  final Value<int?> pageCount;
  final Value<String> tags;
  final Value<DateTime> savedAt;
  final Value<DateTime?> deletedAt;
  const SavedItemsCompanion({
    this.id = const Value.absent(),
    this.sha256 = const Value.absent(),
    this.pageUrl = const Value.absent(),
    this.source = const Value.absent(),
    this.mediaUrl = const Value.absent(),
    this.isOnlineReference = const Value.absent(),
    this.onlineImageUrl = const Value.absent(),
    this.onlinePreviewUrl = const Value.absent(),
    this.authorName = const Value.absent(),
    this.kind = const Value.absent(),
    this.rating = const Value.absent(),
    this.isR18Confirmed = const Value.absent(),
    this.width = const Value.absent(),
    this.height = const Value.absent(),
    this.durationSeconds = const Value.absent(),
    this.pageCount = const Value.absent(),
    this.tags = const Value.absent(),
    this.savedAt = const Value.absent(),
    this.deletedAt = const Value.absent(),
  });
  SavedItemsCompanion.insert({
    this.id = const Value.absent(),
    required String sha256,
    required String pageUrl,
    required String source,
    required String mediaUrl,
    this.isOnlineReference = const Value.absent(),
    this.onlineImageUrl = const Value.absent(),
    this.onlinePreviewUrl = const Value.absent(),
    required String authorName,
    required String kind,
    required String rating,
    this.isR18Confirmed = const Value.absent(),
    this.width = const Value.absent(),
    this.height = const Value.absent(),
    this.durationSeconds = const Value.absent(),
    this.pageCount = const Value.absent(),
    required String tags,
    required DateTime savedAt,
    this.deletedAt = const Value.absent(),
  })  : sha256 = Value(sha256),
        pageUrl = Value(pageUrl),
        source = Value(source),
        mediaUrl = Value(mediaUrl),
        authorName = Value(authorName),
        kind = Value(kind),
        rating = Value(rating),
        tags = Value(tags),
        savedAt = Value(savedAt);
  static Insertable<SavedItem> custom({
    Expression<int>? id,
    Expression<String>? sha256,
    Expression<String>? pageUrl,
    Expression<String>? source,
    Expression<String>? mediaUrl,
    Expression<bool>? isOnlineReference,
    Expression<String>? onlineImageUrl,
    Expression<String>? onlinePreviewUrl,
    Expression<String>? authorName,
    Expression<String>? kind,
    Expression<String>? rating,
    Expression<bool>? isR18Confirmed,
    Expression<int>? width,
    Expression<int>? height,
    Expression<int>? durationSeconds,
    Expression<int>? pageCount,
    Expression<String>? tags,
    Expression<DateTime>? savedAt,
    Expression<DateTime>? deletedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (sha256 != null) 'sha256': sha256,
      if (pageUrl != null) 'page_url': pageUrl,
      if (source != null) 'source': source,
      if (mediaUrl != null) 'media_url': mediaUrl,
      if (isOnlineReference != null) 'is_online_reference': isOnlineReference,
      if (onlineImageUrl != null) 'online_image_url': onlineImageUrl,
      if (onlinePreviewUrl != null) 'online_preview_url': onlinePreviewUrl,
      if (authorName != null) 'author_name': authorName,
      if (kind != null) 'kind': kind,
      if (rating != null) 'rating': rating,
      if (isR18Confirmed != null) 'is_r18_confirmed': isR18Confirmed,
      if (width != null) 'width': width,
      if (height != null) 'height': height,
      if (durationSeconds != null) 'duration_seconds': durationSeconds,
      if (pageCount != null) 'page_count': pageCount,
      if (tags != null) 'tags': tags,
      if (savedAt != null) 'saved_at': savedAt,
      if (deletedAt != null) 'deleted_at': deletedAt,
    });
  }

  SavedItemsCompanion copyWith(
      {Value<int>? id,
      Value<String>? sha256,
      Value<String>? pageUrl,
      Value<String>? source,
      Value<String>? mediaUrl,
      Value<bool?>? isOnlineReference,
      Value<String?>? onlineImageUrl,
      Value<String?>? onlinePreviewUrl,
      Value<String>? authorName,
      Value<String>? kind,
      Value<String>? rating,
      Value<bool?>? isR18Confirmed,
      Value<int?>? width,
      Value<int?>? height,
      Value<int?>? durationSeconds,
      Value<int?>? pageCount,
      Value<String>? tags,
      Value<DateTime>? savedAt,
      Value<DateTime?>? deletedAt}) {
    return SavedItemsCompanion(
      id: id ?? this.id,
      sha256: sha256 ?? this.sha256,
      pageUrl: pageUrl ?? this.pageUrl,
      source: source ?? this.source,
      mediaUrl: mediaUrl ?? this.mediaUrl,
      isOnlineReference: isOnlineReference ?? this.isOnlineReference,
      onlineImageUrl: onlineImageUrl ?? this.onlineImageUrl,
      onlinePreviewUrl: onlinePreviewUrl ?? this.onlinePreviewUrl,
      authorName: authorName ?? this.authorName,
      kind: kind ?? this.kind,
      rating: rating ?? this.rating,
      isR18Confirmed: isR18Confirmed ?? this.isR18Confirmed,
      width: width ?? this.width,
      height: height ?? this.height,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      pageCount: pageCount ?? this.pageCount,
      tags: tags ?? this.tags,
      savedAt: savedAt ?? this.savedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (sha256.present) {
      map['sha256'] = Variable<String>(sha256.value);
    }
    if (pageUrl.present) {
      map['page_url'] = Variable<String>(pageUrl.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (mediaUrl.present) {
      map['media_url'] = Variable<String>(mediaUrl.value);
    }
    if (isOnlineReference.present) {
      map['is_online_reference'] = Variable<bool>(isOnlineReference.value);
    }
    if (onlineImageUrl.present) {
      map['online_image_url'] = Variable<String>(onlineImageUrl.value);
    }
    if (onlinePreviewUrl.present) {
      map['online_preview_url'] = Variable<String>(onlinePreviewUrl.value);
    }
    if (authorName.present) {
      map['author_name'] = Variable<String>(authorName.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (rating.present) {
      map['rating'] = Variable<String>(rating.value);
    }
    if (isR18Confirmed.present) {
      map['is_r18_confirmed'] = Variable<bool>(isR18Confirmed.value);
    }
    if (width.present) {
      map['width'] = Variable<int>(width.value);
    }
    if (height.present) {
      map['height'] = Variable<int>(height.value);
    }
    if (durationSeconds.present) {
      map['duration_seconds'] = Variable<int>(durationSeconds.value);
    }
    if (pageCount.present) {
      map['page_count'] = Variable<int>(pageCount.value);
    }
    if (tags.present) {
      map['tags'] = Variable<String>(tags.value);
    }
    if (savedAt.present) {
      map['saved_at'] = Variable<DateTime>(savedAt.value);
    }
    if (deletedAt.present) {
      map['deleted_at'] = Variable<DateTime>(deletedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SavedItemsCompanion(')
          ..write('id: $id, ')
          ..write('sha256: $sha256, ')
          ..write('pageUrl: $pageUrl, ')
          ..write('source: $source, ')
          ..write('mediaUrl: $mediaUrl, ')
          ..write('isOnlineReference: $isOnlineReference, ')
          ..write('onlineImageUrl: $onlineImageUrl, ')
          ..write('onlinePreviewUrl: $onlinePreviewUrl, ')
          ..write('authorName: $authorName, ')
          ..write('kind: $kind, ')
          ..write('rating: $rating, ')
          ..write('isR18Confirmed: $isR18Confirmed, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('durationSeconds: $durationSeconds, ')
          ..write('pageCount: $pageCount, ')
          ..write('tags: $tags, ')
          ..write('savedAt: $savedAt, ')
          ..write('deletedAt: $deletedAt')
          ..write(')'))
        .toString();
  }
}

class $CollectionsTable extends Collections
    with TableInfo<$CollectionsTable, Collection> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CollectionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: true,
      defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [id, name, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'collections';
  @override
  VerificationContext validateIntegrity(Insertable<Collection> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Collection map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Collection(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $CollectionsTable createAlias(String alias) {
    return $CollectionsTable(attachedDatabase, alias);
  }
}

class Collection extends DataClass implements Insertable<Collection> {
  final int id;

  /// 收藏夹名称，非空且唯一。
  final String name;
  final DateTime createdAt;
  const Collection(
      {required this.id, required this.name, required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['name'] = Variable<String>(name);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  CollectionsCompanion toCompanion(bool nullToAbsent) {
    return CollectionsCompanion(
      id: Value(id),
      name: Value(name),
      createdAt: Value(createdAt),
    );
  }

  factory Collection.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Collection(
      id: serializer.fromJson<int>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'name': serializer.toJson<String>(name),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  Collection copyWith({int? id, String? name, DateTime? createdAt}) =>
      Collection(
        id: id ?? this.id,
        name: name ?? this.name,
        createdAt: createdAt ?? this.createdAt,
      );
  Collection copyWithCompanion(CollectionsCompanion data) {
    return Collection(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Collection(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Collection &&
          other.id == this.id &&
          other.name == this.name &&
          other.createdAt == this.createdAt);
}

class CollectionsCompanion extends UpdateCompanion<Collection> {
  final Value<int> id;
  final Value<String> name;
  final Value<DateTime> createdAt;
  const CollectionsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  CollectionsCompanion.insert({
    this.id = const Value.absent(),
    required String name,
    required DateTime createdAt,
  })  : name = Value(name),
        createdAt = Value(createdAt);
  static Insertable<Collection> custom({
    Expression<int>? id,
    Expression<String>? name,
    Expression<DateTime>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  CollectionsCompanion copyWith(
      {Value<int>? id, Value<String>? name, Value<DateTime>? createdAt}) {
    return CollectionsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CollectionsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $CollectionItemsTable extends CollectionItems
    with TableInfo<$CollectionItemsTable, CollectionItem> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CollectionItemsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _collectionIdMeta =
      const VerificationMeta('collectionId');
  @override
  late final GeneratedColumn<int> collectionId = GeneratedColumn<int>(
      'collection_id', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: true,
      defaultConstraints: GeneratedColumn.constraintIsAlways(
          'REFERENCES collections (id) ON DELETE CASCADE'));
  static const VerificationMeta _itemIdMeta = const VerificationMeta('itemId');
  @override
  late final GeneratedColumn<int> itemId = GeneratedColumn<int>(
      'item_id', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: true,
      defaultConstraints: GeneratedColumn.constraintIsAlways(
          'REFERENCES saved_items (id) ON DELETE CASCADE'));
  static const VerificationMeta _addedAtMeta =
      const VerificationMeta('addedAt');
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
      'added_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [collectionId, itemId, addedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'collection_items';
  @override
  VerificationContext validateIntegrity(Insertable<CollectionItem> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('collection_id')) {
      context.handle(
          _collectionIdMeta,
          collectionId.isAcceptableOrUnknown(
              data['collection_id']!, _collectionIdMeta));
    } else if (isInserting) {
      context.missing(_collectionIdMeta);
    }
    if (data.containsKey('item_id')) {
      context.handle(_itemIdMeta,
          itemId.isAcceptableOrUnknown(data['item_id']!, _itemIdMeta));
    } else if (isInserting) {
      context.missing(_itemIdMeta);
    }
    if (data.containsKey('added_at')) {
      context.handle(_addedAtMeta,
          addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta));
    } else if (isInserting) {
      context.missing(_addedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {collectionId, itemId};
  @override
  CollectionItem map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CollectionItem(
      collectionId: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}collection_id'])!,
      itemId: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}item_id'])!,
      addedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}added_at'])!,
    );
  }

  @override
  $CollectionItemsTable createAlias(String alias) {
    return $CollectionItemsTable(attachedDatabase, alias);
  }
}

class CollectionItem extends DataClass implements Insertable<CollectionItem> {
  final int collectionId;
  final int itemId;
  final DateTime addedAt;
  const CollectionItem(
      {required this.collectionId,
      required this.itemId,
      required this.addedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['collection_id'] = Variable<int>(collectionId);
    map['item_id'] = Variable<int>(itemId);
    map['added_at'] = Variable<DateTime>(addedAt);
    return map;
  }

  CollectionItemsCompanion toCompanion(bool nullToAbsent) {
    return CollectionItemsCompanion(
      collectionId: Value(collectionId),
      itemId: Value(itemId),
      addedAt: Value(addedAt),
    );
  }

  factory CollectionItem.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CollectionItem(
      collectionId: serializer.fromJson<int>(json['collectionId']),
      itemId: serializer.fromJson<int>(json['itemId']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'collectionId': serializer.toJson<int>(collectionId),
      'itemId': serializer.toJson<int>(itemId),
      'addedAt': serializer.toJson<DateTime>(addedAt),
    };
  }

  CollectionItem copyWith(
          {int? collectionId, int? itemId, DateTime? addedAt}) =>
      CollectionItem(
        collectionId: collectionId ?? this.collectionId,
        itemId: itemId ?? this.itemId,
        addedAt: addedAt ?? this.addedAt,
      );
  CollectionItem copyWithCompanion(CollectionItemsCompanion data) {
    return CollectionItem(
      collectionId: data.collectionId.present
          ? data.collectionId.value
          : this.collectionId,
      itemId: data.itemId.present ? data.itemId.value : this.itemId,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CollectionItem(')
          ..write('collectionId: $collectionId, ')
          ..write('itemId: $itemId, ')
          ..write('addedAt: $addedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(collectionId, itemId, addedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CollectionItem &&
          other.collectionId == this.collectionId &&
          other.itemId == this.itemId &&
          other.addedAt == this.addedAt);
}

class CollectionItemsCompanion extends UpdateCompanion<CollectionItem> {
  final Value<int> collectionId;
  final Value<int> itemId;
  final Value<DateTime> addedAt;
  final Value<int> rowid;
  const CollectionItemsCompanion({
    this.collectionId = const Value.absent(),
    this.itemId = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CollectionItemsCompanion.insert({
    required int collectionId,
    required int itemId,
    required DateTime addedAt,
    this.rowid = const Value.absent(),
  })  : collectionId = Value(collectionId),
        itemId = Value(itemId),
        addedAt = Value(addedAt);
  static Insertable<CollectionItem> custom({
    Expression<int>? collectionId,
    Expression<int>? itemId,
    Expression<DateTime>? addedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (collectionId != null) 'collection_id': collectionId,
      if (itemId != null) 'item_id': itemId,
      if (addedAt != null) 'added_at': addedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CollectionItemsCompanion copyWith(
      {Value<int>? collectionId,
      Value<int>? itemId,
      Value<DateTime>? addedAt,
      Value<int>? rowid}) {
    return CollectionItemsCompanion(
      collectionId: collectionId ?? this.collectionId,
      itemId: itemId ?? this.itemId,
      addedAt: addedAt ?? this.addedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (collectionId.present) {
      map['collection_id'] = Variable<int>(collectionId.value);
    }
    if (itemId.present) {
      map['item_id'] = Variable<int>(itemId.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CollectionItemsCompanion(')
          ..write('collectionId: $collectionId, ')
          ..write('itemId: $itemId, ')
          ..write('addedAt: $addedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$SavedDatabase extends GeneratedDatabase {
  _$SavedDatabase(QueryExecutor e) : super(e);
  $SavedDatabaseManager get managers => $SavedDatabaseManager(this);
  late final $SavedItemsTable savedItems = $SavedItemsTable(this);
  late final $CollectionsTable collections = $CollectionsTable(this);
  late final $CollectionItemsTable collectionItems =
      $CollectionItemsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities =>
      [savedItems, collections, collectionItems];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules(
        [
          WritePropagation(
            on: TableUpdateQuery.onTableName('collections',
                limitUpdateKind: UpdateKind.delete),
            result: [
              TableUpdate('collection_items', kind: UpdateKind.delete),
            ],
          ),
          WritePropagation(
            on: TableUpdateQuery.onTableName('saved_items',
                limitUpdateKind: UpdateKind.delete),
            result: [
              TableUpdate('collection_items', kind: UpdateKind.delete),
            ],
          ),
        ],
      );
}

typedef $$SavedItemsTableCreateCompanionBuilder = SavedItemsCompanion Function({
  Value<int> id,
  required String sha256,
  required String pageUrl,
  required String source,
  required String mediaUrl,
  Value<bool?> isOnlineReference,
  Value<String?> onlineImageUrl,
  Value<String?> onlinePreviewUrl,
  required String authorName,
  required String kind,
  required String rating,
  Value<bool?> isR18Confirmed,
  Value<int?> width,
  Value<int?> height,
  Value<int?> durationSeconds,
  Value<int?> pageCount,
  required String tags,
  required DateTime savedAt,
  Value<DateTime?> deletedAt,
});
typedef $$SavedItemsTableUpdateCompanionBuilder = SavedItemsCompanion Function({
  Value<int> id,
  Value<String> sha256,
  Value<String> pageUrl,
  Value<String> source,
  Value<String> mediaUrl,
  Value<bool?> isOnlineReference,
  Value<String?> onlineImageUrl,
  Value<String?> onlinePreviewUrl,
  Value<String> authorName,
  Value<String> kind,
  Value<String> rating,
  Value<bool?> isR18Confirmed,
  Value<int?> width,
  Value<int?> height,
  Value<int?> durationSeconds,
  Value<int?> pageCount,
  Value<String> tags,
  Value<DateTime> savedAt,
  Value<DateTime?> deletedAt,
});

final class $$SavedItemsTableReferences
    extends BaseReferences<_$SavedDatabase, $SavedItemsTable, SavedItem> {
  $$SavedItemsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$CollectionItemsTable, List<CollectionItem>>
      _collectionItemsRefsTable(_$SavedDatabase db) =>
          MultiTypedResultKey.fromTable(db.collectionItems,
              aliasName: 'saved_items__id__collection_items__item_id');

  $$CollectionItemsTableProcessedTableManager get collectionItemsRefs {
    final manager =
        $$CollectionItemsTableTableManager($_db, $_db.collectionItems)
            .filter((f) => f.itemId.id.sqlEquals($_itemColumn<int>('id')!));

    final cache =
        $_typedResult.readTableOrNull(_collectionItemsRefsTable($_db));
    return ProcessedTableManager(
        manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$SavedItemsTableFilterComposer
    extends Composer<_$SavedDatabase, $SavedItemsTable> {
  $$SavedItemsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sha256 => $composableBuilder(
      column: $table.sha256, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get pageUrl => $composableBuilder(
      column: $table.pageUrl, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get source => $composableBuilder(
      column: $table.source, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get mediaUrl => $composableBuilder(
      column: $table.mediaUrl, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isOnlineReference => $composableBuilder(
      column: $table.isOnlineReference,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get onlineImageUrl => $composableBuilder(
      column: $table.onlineImageUrl,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get onlinePreviewUrl => $composableBuilder(
      column: $table.onlinePreviewUrl,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get authorName => $composableBuilder(
      column: $table.authorName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get kind => $composableBuilder(
      column: $table.kind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get rating => $composableBuilder(
      column: $table.rating, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isR18Confirmed => $composableBuilder(
      column: $table.isR18Confirmed,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get width => $composableBuilder(
      column: $table.width, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get height => $composableBuilder(
      column: $table.height, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get durationSeconds => $composableBuilder(
      column: $table.durationSeconds,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get pageCount => $composableBuilder(
      column: $table.pageCount, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get tags => $composableBuilder(
      column: $table.tags, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get savedAt => $composableBuilder(
      column: $table.savedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get deletedAt => $composableBuilder(
      column: $table.deletedAt, builder: (column) => ColumnFilters(column));

  Expression<bool> collectionItemsRefs(
      Expression<bool> Function($$CollectionItemsTableFilterComposer f) f) {
    final $$CollectionItemsTableFilterComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.id,
        referencedTable: $db.collectionItems,
        getReferencedColumn: (t) => t.itemId,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$CollectionItemsTableFilterComposer(
              $db: $db,
              $table: $db.collectionItems,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return f(composer);
  }
}

class $$SavedItemsTableOrderingComposer
    extends Composer<_$SavedDatabase, $SavedItemsTable> {
  $$SavedItemsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sha256 => $composableBuilder(
      column: $table.sha256, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get pageUrl => $composableBuilder(
      column: $table.pageUrl, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get source => $composableBuilder(
      column: $table.source, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get mediaUrl => $composableBuilder(
      column: $table.mediaUrl, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isOnlineReference => $composableBuilder(
      column: $table.isOnlineReference,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get onlineImageUrl => $composableBuilder(
      column: $table.onlineImageUrl,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get onlinePreviewUrl => $composableBuilder(
      column: $table.onlinePreviewUrl,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get authorName => $composableBuilder(
      column: $table.authorName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get kind => $composableBuilder(
      column: $table.kind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get rating => $composableBuilder(
      column: $table.rating, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isR18Confirmed => $composableBuilder(
      column: $table.isR18Confirmed,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get width => $composableBuilder(
      column: $table.width, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get height => $composableBuilder(
      column: $table.height, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get durationSeconds => $composableBuilder(
      column: $table.durationSeconds,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get pageCount => $composableBuilder(
      column: $table.pageCount, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get tags => $composableBuilder(
      column: $table.tags, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get savedAt => $composableBuilder(
      column: $table.savedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get deletedAt => $composableBuilder(
      column: $table.deletedAt, builder: (column) => ColumnOrderings(column));
}

class $$SavedItemsTableAnnotationComposer
    extends Composer<_$SavedDatabase, $SavedItemsTable> {
  $$SavedItemsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get sha256 =>
      $composableBuilder(column: $table.sha256, builder: (column) => column);

  GeneratedColumn<String> get pageUrl =>
      $composableBuilder(column: $table.pageUrl, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get mediaUrl =>
      $composableBuilder(column: $table.mediaUrl, builder: (column) => column);

  GeneratedColumn<bool> get isOnlineReference => $composableBuilder(
      column: $table.isOnlineReference, builder: (column) => column);

  GeneratedColumn<String> get onlineImageUrl => $composableBuilder(
      column: $table.onlineImageUrl, builder: (column) => column);

  GeneratedColumn<String> get onlinePreviewUrl => $composableBuilder(
      column: $table.onlinePreviewUrl, builder: (column) => column);

  GeneratedColumn<String> get authorName => $composableBuilder(
      column: $table.authorName, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get rating =>
      $composableBuilder(column: $table.rating, builder: (column) => column);

  GeneratedColumn<bool> get isR18Confirmed => $composableBuilder(
      column: $table.isR18Confirmed, builder: (column) => column);

  GeneratedColumn<int> get width =>
      $composableBuilder(column: $table.width, builder: (column) => column);

  GeneratedColumn<int> get height =>
      $composableBuilder(column: $table.height, builder: (column) => column);

  GeneratedColumn<int> get durationSeconds => $composableBuilder(
      column: $table.durationSeconds, builder: (column) => column);

  GeneratedColumn<int> get pageCount =>
      $composableBuilder(column: $table.pageCount, builder: (column) => column);

  GeneratedColumn<String> get tags =>
      $composableBuilder(column: $table.tags, builder: (column) => column);

  GeneratedColumn<DateTime> get savedAt =>
      $composableBuilder(column: $table.savedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get deletedAt =>
      $composableBuilder(column: $table.deletedAt, builder: (column) => column);

  Expression<T> collectionItemsRefs<T extends Object>(
      Expression<T> Function($$CollectionItemsTableAnnotationComposer a) f) {
    final $$CollectionItemsTableAnnotationComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.id,
        referencedTable: $db.collectionItems,
        getReferencedColumn: (t) => t.itemId,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$CollectionItemsTableAnnotationComposer(
              $db: $db,
              $table: $db.collectionItems,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return f(composer);
  }
}

class $$SavedItemsTableTableManager extends RootTableManager<
    _$SavedDatabase,
    $SavedItemsTable,
    SavedItem,
    $$SavedItemsTableFilterComposer,
    $$SavedItemsTableOrderingComposer,
    $$SavedItemsTableAnnotationComposer,
    $$SavedItemsTableCreateCompanionBuilder,
    $$SavedItemsTableUpdateCompanionBuilder,
    (SavedItem, $$SavedItemsTableReferences),
    SavedItem,
    PrefetchHooks Function({bool collectionItemsRefs})> {
  $$SavedItemsTableTableManager(_$SavedDatabase db, $SavedItemsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SavedItemsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SavedItemsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SavedItemsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> sha256 = const Value.absent(),
            Value<String> pageUrl = const Value.absent(),
            Value<String> source = const Value.absent(),
            Value<String> mediaUrl = const Value.absent(),
            Value<bool?> isOnlineReference = const Value.absent(),
            Value<String?> onlineImageUrl = const Value.absent(),
            Value<String?> onlinePreviewUrl = const Value.absent(),
            Value<String> authorName = const Value.absent(),
            Value<String> kind = const Value.absent(),
            Value<String> rating = const Value.absent(),
            Value<bool?> isR18Confirmed = const Value.absent(),
            Value<int?> width = const Value.absent(),
            Value<int?> height = const Value.absent(),
            Value<int?> durationSeconds = const Value.absent(),
            Value<int?> pageCount = const Value.absent(),
            Value<String> tags = const Value.absent(),
            Value<DateTime> savedAt = const Value.absent(),
            Value<DateTime?> deletedAt = const Value.absent(),
          }) =>
              SavedItemsCompanion(
            id: id,
            sha256: sha256,
            pageUrl: pageUrl,
            source: source,
            mediaUrl: mediaUrl,
            isOnlineReference: isOnlineReference,
            onlineImageUrl: onlineImageUrl,
            onlinePreviewUrl: onlinePreviewUrl,
            authorName: authorName,
            kind: kind,
            rating: rating,
            isR18Confirmed: isR18Confirmed,
            width: width,
            height: height,
            durationSeconds: durationSeconds,
            pageCount: pageCount,
            tags: tags,
            savedAt: savedAt,
            deletedAt: deletedAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String sha256,
            required String pageUrl,
            required String source,
            required String mediaUrl,
            Value<bool?> isOnlineReference = const Value.absent(),
            Value<String?> onlineImageUrl = const Value.absent(),
            Value<String?> onlinePreviewUrl = const Value.absent(),
            required String authorName,
            required String kind,
            required String rating,
            Value<bool?> isR18Confirmed = const Value.absent(),
            Value<int?> width = const Value.absent(),
            Value<int?> height = const Value.absent(),
            Value<int?> durationSeconds = const Value.absent(),
            Value<int?> pageCount = const Value.absent(),
            required String tags,
            required DateTime savedAt,
            Value<DateTime?> deletedAt = const Value.absent(),
          }) =>
              SavedItemsCompanion.insert(
            id: id,
            sha256: sha256,
            pageUrl: pageUrl,
            source: source,
            mediaUrl: mediaUrl,
            isOnlineReference: isOnlineReference,
            onlineImageUrl: onlineImageUrl,
            onlinePreviewUrl: onlinePreviewUrl,
            authorName: authorName,
            kind: kind,
            rating: rating,
            isR18Confirmed: isR18Confirmed,
            width: width,
            height: height,
            durationSeconds: durationSeconds,
            pageCount: pageCount,
            tags: tags,
            savedAt: savedAt,
            deletedAt: deletedAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$SavedItemsTable, SavedItem>(table),
                    $$SavedItemsTableReferences(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: ({collectionItemsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (collectionItemsRefs) db.collectionItems
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (collectionItemsRefs)
                    await $_getPrefetchedDataByColumns<
                            SavedItem,
                            $SavedItemsTable,
                            CollectionItem,
                            $CollectionItemsTable>(
                        currentTable: table,
                        referencedTable: $$SavedItemsTableReferences
                            ._collectionItemsRefsTable(db),
                        managerFromTypedResult: (p0) =>
                            $$SavedItemsTableReferences(db, table, p0)
                                .collectionItemsRefs,
                        currentColumn: 'id',
                        referencedColumn: 'item_id',
                        typedResults: items)
                ];
              },
            );
          },
        ));
}

typedef $$SavedItemsTableProcessedTableManager = ProcessedTableManager<
    _$SavedDatabase,
    $SavedItemsTable,
    SavedItem,
    $$SavedItemsTableFilterComposer,
    $$SavedItemsTableOrderingComposer,
    $$SavedItemsTableAnnotationComposer,
    $$SavedItemsTableCreateCompanionBuilder,
    $$SavedItemsTableUpdateCompanionBuilder,
    (SavedItem, $$SavedItemsTableReferences),
    SavedItem,
    PrefetchHooks Function({bool collectionItemsRefs})>;
typedef $$CollectionsTableCreateCompanionBuilder = CollectionsCompanion
    Function({
  Value<int> id,
  required String name,
  required DateTime createdAt,
});
typedef $$CollectionsTableUpdateCompanionBuilder = CollectionsCompanion
    Function({
  Value<int> id,
  Value<String> name,
  Value<DateTime> createdAt,
});

final class $$CollectionsTableReferences
    extends BaseReferences<_$SavedDatabase, $CollectionsTable, Collection> {
  $$CollectionsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$CollectionItemsTable, List<CollectionItem>>
      _collectionItemsRefsTable(_$SavedDatabase db) =>
          MultiTypedResultKey.fromTable(db.collectionItems,
              aliasName: 'collections__id__collection_items__collection_id');

  $$CollectionItemsTableProcessedTableManager get collectionItemsRefs {
    final manager = $$CollectionItemsTableTableManager(
            $_db, $_db.collectionItems)
        .filter((f) => f.collectionId.id.sqlEquals($_itemColumn<int>('id')!));

    final cache =
        $_typedResult.readTableOrNull(_collectionItemsRefsTable($_db));
    return ProcessedTableManager(
        manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$CollectionsTableFilterComposer
    extends Composer<_$SavedDatabase, $CollectionsTable> {
  $$CollectionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  Expression<bool> collectionItemsRefs(
      Expression<bool> Function($$CollectionItemsTableFilterComposer f) f) {
    final $$CollectionItemsTableFilterComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.id,
        referencedTable: $db.collectionItems,
        getReferencedColumn: (t) => t.collectionId,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$CollectionItemsTableFilterComposer(
              $db: $db,
              $table: $db.collectionItems,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return f(composer);
  }
}

class $$CollectionsTableOrderingComposer
    extends Composer<_$SavedDatabase, $CollectionsTable> {
  $$CollectionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$CollectionsTableAnnotationComposer
    extends Composer<_$SavedDatabase, $CollectionsTable> {
  $$CollectionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  Expression<T> collectionItemsRefs<T extends Object>(
      Expression<T> Function($$CollectionItemsTableAnnotationComposer a) f) {
    final $$CollectionItemsTableAnnotationComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.id,
        referencedTable: $db.collectionItems,
        getReferencedColumn: (t) => t.collectionId,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$CollectionItemsTableAnnotationComposer(
              $db: $db,
              $table: $db.collectionItems,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return f(composer);
  }
}

class $$CollectionsTableTableManager extends RootTableManager<
    _$SavedDatabase,
    $CollectionsTable,
    Collection,
    $$CollectionsTableFilterComposer,
    $$CollectionsTableOrderingComposer,
    $$CollectionsTableAnnotationComposer,
    $$CollectionsTableCreateCompanionBuilder,
    $$CollectionsTableUpdateCompanionBuilder,
    (Collection, $$CollectionsTableReferences),
    Collection,
    PrefetchHooks Function({bool collectionItemsRefs})> {
  $$CollectionsTableTableManager(_$SavedDatabase db, $CollectionsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CollectionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CollectionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CollectionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
          }) =>
              CollectionsCompanion(
            id: id,
            name: name,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String name,
            required DateTime createdAt,
          }) =>
              CollectionsCompanion.insert(
            id: id,
            name: name,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$CollectionsTable, Collection>(table),
                    $$CollectionsTableReferences(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: ({collectionItemsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (collectionItemsRefs) db.collectionItems
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (collectionItemsRefs)
                    await $_getPrefetchedDataByColumns<
                            Collection,
                            $CollectionsTable,
                            CollectionItem,
                            $CollectionItemsTable>(
                        currentTable: table,
                        referencedTable: $$CollectionsTableReferences
                            ._collectionItemsRefsTable(db),
                        managerFromTypedResult: (p0) =>
                            $$CollectionsTableReferences(db, table, p0)
                                .collectionItemsRefs,
                        currentColumn: 'id',
                        referencedColumn: 'collection_id',
                        typedResults: items)
                ];
              },
            );
          },
        ));
}

typedef $$CollectionsTableProcessedTableManager = ProcessedTableManager<
    _$SavedDatabase,
    $CollectionsTable,
    Collection,
    $$CollectionsTableFilterComposer,
    $$CollectionsTableOrderingComposer,
    $$CollectionsTableAnnotationComposer,
    $$CollectionsTableCreateCompanionBuilder,
    $$CollectionsTableUpdateCompanionBuilder,
    (Collection, $$CollectionsTableReferences),
    Collection,
    PrefetchHooks Function({bool collectionItemsRefs})>;
typedef $$CollectionItemsTableCreateCompanionBuilder = CollectionItemsCompanion
    Function({
  required int collectionId,
  required int itemId,
  required DateTime addedAt,
  Value<int> rowid,
});
typedef $$CollectionItemsTableUpdateCompanionBuilder = CollectionItemsCompanion
    Function({
  Value<int> collectionId,
  Value<int> itemId,
  Value<DateTime> addedAt,
  Value<int> rowid,
});

final class $$CollectionItemsTableReferences extends BaseReferences<
    _$SavedDatabase, $CollectionItemsTable, CollectionItem> {
  $$CollectionItemsTableReferences(
      super.$_db, super.$_table, super.$_typedResult);

  static $CollectionsTable _collectionIdTable(_$SavedDatabase db) =>
      db.collections
          .createAlias('collection_items__collection_id__collections__id');

  $$CollectionsTableProcessedTableManager get collectionId {
    final $_column = $_itemColumn<int>('collection_id')!;

    final manager = $$CollectionsTableTableManager($_db, $_db.collections)
        .filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_collectionIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
        manager.$state.copyWith(prefetchedData: [item]));
  }

  static $SavedItemsTable _itemIdTable(_$SavedDatabase db) =>
      db.savedItems.createAlias('collection_items__item_id__saved_items__id');

  $$SavedItemsTableProcessedTableManager get itemId {
    final $_column = $_itemColumn<int>('item_id')!;

    final manager = $$SavedItemsTableTableManager($_db, $_db.savedItems)
        .filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_itemIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
        manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$CollectionItemsTableFilterComposer
    extends Composer<_$SavedDatabase, $CollectionItemsTable> {
  $$CollectionItemsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<DateTime> get addedAt => $composableBuilder(
      column: $table.addedAt, builder: (column) => ColumnFilters(column));

  $$CollectionsTableFilterComposer get collectionId {
    final $$CollectionsTableFilterComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.collectionId,
        referencedTable: $db.collections,
        getReferencedColumn: (t) => t.id,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$CollectionsTableFilterComposer(
              $db: $db,
              $table: $db.collections,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return composer;
  }

  $$SavedItemsTableFilterComposer get itemId {
    final $$SavedItemsTableFilterComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.itemId,
        referencedTable: $db.savedItems,
        getReferencedColumn: (t) => t.id,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$SavedItemsTableFilterComposer(
              $db: $db,
              $table: $db.savedItems,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return composer;
  }
}

class $$CollectionItemsTableOrderingComposer
    extends Composer<_$SavedDatabase, $CollectionItemsTable> {
  $$CollectionItemsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
      column: $table.addedAt, builder: (column) => ColumnOrderings(column));

  $$CollectionsTableOrderingComposer get collectionId {
    final $$CollectionsTableOrderingComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.collectionId,
        referencedTable: $db.collections,
        getReferencedColumn: (t) => t.id,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$CollectionsTableOrderingComposer(
              $db: $db,
              $table: $db.collections,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return composer;
  }

  $$SavedItemsTableOrderingComposer get itemId {
    final $$SavedItemsTableOrderingComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.itemId,
        referencedTable: $db.savedItems,
        getReferencedColumn: (t) => t.id,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$SavedItemsTableOrderingComposer(
              $db: $db,
              $table: $db.savedItems,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return composer;
  }
}

class $$CollectionItemsTableAnnotationComposer
    extends Composer<_$SavedDatabase, $CollectionItemsTable> {
  $$CollectionItemsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);

  $$CollectionsTableAnnotationComposer get collectionId {
    final $$CollectionsTableAnnotationComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.collectionId,
        referencedTable: $db.collections,
        getReferencedColumn: (t) => t.id,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$CollectionsTableAnnotationComposer(
              $db: $db,
              $table: $db.collections,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return composer;
  }

  $$SavedItemsTableAnnotationComposer get itemId {
    final $$SavedItemsTableAnnotationComposer composer = $composerBuilder(
        composer: this,
        getCurrentColumn: (t) => t.itemId,
        referencedTable: $db.savedItems,
        getReferencedColumn: (t) => t.id,
        builder: (joinBuilder,
                {$addJoinBuilderToRootComposer,
                $removeJoinBuilderFromRootComposer}) =>
            $$SavedItemsTableAnnotationComposer(
              $db: $db,
              $table: $db.savedItems,
              $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
              joinBuilder: joinBuilder,
              $removeJoinBuilderFromRootComposer:
                  $removeJoinBuilderFromRootComposer,
            ));
    return composer;
  }
}

class $$CollectionItemsTableTableManager extends RootTableManager<
    _$SavedDatabase,
    $CollectionItemsTable,
    CollectionItem,
    $$CollectionItemsTableFilterComposer,
    $$CollectionItemsTableOrderingComposer,
    $$CollectionItemsTableAnnotationComposer,
    $$CollectionItemsTableCreateCompanionBuilder,
    $$CollectionItemsTableUpdateCompanionBuilder,
    (CollectionItem, $$CollectionItemsTableReferences),
    CollectionItem,
    PrefetchHooks Function({bool collectionId, bool itemId})> {
  $$CollectionItemsTableTableManager(
      _$SavedDatabase db, $CollectionItemsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CollectionItemsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CollectionItemsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CollectionItemsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> collectionId = const Value.absent(),
            Value<int> itemId = const Value.absent(),
            Value<DateTime> addedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CollectionItemsCompanion(
            collectionId: collectionId,
            itemId: itemId,
            addedAt: addedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required int collectionId,
            required int itemId,
            required DateTime addedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              CollectionItemsCompanion.insert(
            collectionId: collectionId,
            itemId: itemId,
            addedAt: addedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$CollectionItemsTable, CollectionItem>(table),
                    $$CollectionItemsTableReferences(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: ({collectionId = false, itemId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins: <
                  T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic>>(state) {
                if (collectionId) {
                  state = state.withJoin(
                    currentTable: table,
                    currentColumn: table.collectionId,
                    referencedTable:
                        $$CollectionItemsTableReferences._collectionIdTable(db),
                    referencedColumn: $$CollectionItemsTableReferences
                        ._collectionIdTable(db)
                        .id,
                  ) as T;
                }
                if (itemId) {
                  state = state.withJoin(
                    currentTable: table,
                    currentColumn: table.itemId,
                    referencedTable:
                        $$CollectionItemsTableReferences._itemIdTable(db),
                    referencedColumn:
                        $$CollectionItemsTableReferences._itemIdTable(db).id,
                  ) as T;
                }

                return state;
              },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ));
}

typedef $$CollectionItemsTableProcessedTableManager = ProcessedTableManager<
    _$SavedDatabase,
    $CollectionItemsTable,
    CollectionItem,
    $$CollectionItemsTableFilterComposer,
    $$CollectionItemsTableOrderingComposer,
    $$CollectionItemsTableAnnotationComposer,
    $$CollectionItemsTableCreateCompanionBuilder,
    $$CollectionItemsTableUpdateCompanionBuilder,
    (CollectionItem, $$CollectionItemsTableReferences),
    CollectionItem,
    PrefetchHooks Function({bool collectionId, bool itemId})>;

class $SavedDatabaseManager {
  final _$SavedDatabase _db;
  $SavedDatabaseManager(this._db);
  $$SavedItemsTableTableManager get savedItems =>
      $$SavedItemsTableTableManager(_db, _db.savedItems);
  $$CollectionsTableTableManager get collections =>
      $$CollectionsTableTableManager(_db, _db.collections);
  $$CollectionItemsTableTableManager get collectionItems =>
      $$CollectionItemsTableTableManager(_db, _db.collectionItems);
}
