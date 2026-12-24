import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';
import 'package:uuid/uuid.dart';
import '../api.dart';
import '../compact_ui.dart';
import '../language.dart';
import '../ui.dart';
import 'community.dart';
import 'people.dart';
import 'organizer.dart';

class _MarketImage extends StatefulWidget {
  const _MarketImage({
    required this.api,
    required this.path,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
  });

  final SankofaApi api;
  final String path;
  final double? width;
  final double? height;
  final BoxFit fit;

  @override
  State<_MarketImage> createState() => _MarketImageState();
}

class _MarketImageState extends State<_MarketImage> {
  late Future<Uint8List> image;

  @override
  void initState() {
    super.initState();
    image = widget.api.download(widget.path);
  }

  @override
  void didUpdateWidget(covariant _MarketImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path || oldWidget.api != widget.api) {
      image = widget.api.download(widget.path);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: image,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            return Image.memory(
              snapshot.data!,
              width: widget.width,
              height: widget.height,
              fit: widget.fit,
            );
          }
          return SizedBox(
            width: widget.width,
            height: widget.height,
            child: const Center(child: Icon(Icons.image_outlined)),
          );
        },
      );
}

class _ListingPhotoPicker extends StatelessWidget {
  const _ListingPhotoPicker({
    required this.selection,
    required this.progress,
    required this.maxPhotos,
  });
  final ValueNotifier<List<XFile>> selection;
  final ValueNotifier<double?> progress;
  final int maxPhotos;

  Future<void> choose(BuildContext context) async {
    final remaining = maxPhotos - selection.value.length;
    if (remaining <= 0) {
      notice(context, 'You have reached the 8-photo limit.');
      return;
    }
    final files = await ImagePicker().pickMultiImage(
      imageQuality: 84,
      maxWidth: 1600,
      maxHeight: 1600,
    );
    if (files.isEmpty) return;
    selection.value = [...selection.value, ...files.take(remaining)];
    if (files.length > remaining) {
      notice(context, 'Only the remaining $remaining photo(s) were added.');
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<XFile>>(
        valueListenable: selection,
        builder: (context, files, _) {
          final scheme = Theme.of(context).colorScheme;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Listing photos',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Add clear photos to help buyers understand your offer.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${files.length}/$maxPhotos',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
              ValueListenableBuilder<double?>(
                valueListenable: progress,
                builder: (context, value, _) => value == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: EchoSpace.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Uploading listing photos…'),
                            const SizedBox(height: EchoSpace.xs),
                            LinearProgressIndicator(value: value),
                          ],
                        ),
                      ),
              ),
              const SizedBox(height: EchoSpace.sm),
              if (files.isEmpty)
                InkWell(
                  onTap: maxPhotos == 0 ? null : () => choose(context),
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    height: 116,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 30,
                          color: scheme.primary,
                        ),
                        const SizedBox(height: EchoSpace.xs),
                        Text(
                          'Choose photos',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        Text(
                          'Up to $maxPhotos images · optional',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                SizedBox(
                  height: 116,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount:
                        files.length + (files.length < maxPhotos ? 1 : 0),
                    separatorBuilder: (_, __) =>
                        const SizedBox(width: EchoSpace.sm),
                    itemBuilder: (context, index) {
                      if (index == files.length) {
                        return SizedBox(
                          width: 104,
                          child: OutlinedButton(
                            onPressed: () => choose(context),
                            child:
                                const Icon(Icons.add_photo_alternate_outlined),
                          ),
                        );
                      }
                      final file = files[index];
                      return SizedBox(
                        width: 104,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              FutureBuilder<Uint8List>(
                                future: file.readAsBytes(),
                                builder: (context, snapshot) => snapshot.hasData
                                    ? Image.memory(
                                        snapshot.data!,
                                        fit: BoxFit.cover,
                                      )
                                    : Container(
                                        color: scheme.surfaceContainerHigh,
                                        child: const Center(
                                          child: Icon(Icons.image_outlined),
                                        ),
                                      ),
                              ),
                              Positioned(
                                top: 4,
                                right: 4,
                                child: IconButton.filledTonal(
                                  tooltip: 'Remove photo',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    selection.value = files
                                        .where((item) => item.path != file.path)
                                        .toList();
                                  },
                                  icon: const Icon(Icons.close, size: 16),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: EchoSpace.xs),
                Text(
                  'Tap + to add more, or × to remove a photo.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          );
        },
      );
}

String marketplaceImageMimeType(XFile file, Uint8List bytes) {
  final detected = lookupMimeType('', headerBytes: bytes.take(16).toList()) ??
      file.mimeType ??
      lookupMimeType(file.name);
  if (!const {
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/gif',
  }.contains(detected)) {
    throw ApiException('Choose a JPEG, PNG, WebP or GIF image.');
  }
  return detected!;
}

Future<bool> listingForm(
  BuildContext c,
  SankofaApi api, [
  Json? p,
  Json? business,
]) async {
  final scope = business?['id'] as String? ?? 'individual';
  final saved =
      p == null ? await api.listingDraft(scope) : const <String, dynamic>{};
  final submission = saved['submission_key'] as String? ?? const Uuid().v4();
  String? savedListingId = saved['listing_id'] as String?;
  var uploadedImageCount =
      (saved['uploaded_image_count'] as num?)?.toInt() ?? 0;
  final resumingDraft = p == null && savedListingId != null;
  if (resumingDraft) {
    try {
      p = obj(await api.request('marketplace/listings/$savedListingId/'));
      uploadedImageCount = (p['images'] as List?)?.length ?? uploadedImageCount;
    } on ApiException catch (error) {
      if (!error.isConnectionIssue && error.status != 404) rethrow;
    }
  }
  final initial = p ?? obj(saved['fields']);
  List<Json> countries;
  try {
    countries = await api.allCountries();
  } on ApiException catch (error) {
    if (!error.isConnectionIssue || p != null) rethrow;
    countries = [];
  }
  final currencies = <String, String>{
    for (final country in countries)
      if (country['default_currency'] != null)
        '${country['default_currency']['id']}':
            '${country['default_currency']['code']}',
  };
  final initialCurrency = initial['currency'] as String?;
  if (initialCurrency != null && !currencies.containsKey(initialCurrency)) {
    currencies[initialCurrency] = 'Saved currency';
  }
  if (!c.mounted) return false;
  final existingImages = (p?['images'] as List?)?.length ?? uploadedImageCount;
  final photoSelection = ValueNotifier<List<XFile>>([]);
  final photoProgress = ValueNotifier<double?>(null);
  try {
    return await edit(
      c,
      title: business != null
          ? 'Post for ${business['name']}'
          : p == null
              ? 'Create listing'
              : 'Edit listing',
      description: currencies.isEmpty
          ? 'Reconnect to choose a currency. You can prepare this listing on your phone.'
          : 'Optional coordinates describe a public trading area and use two decimal places.',
      header: _ListingPhotoPicker(
        selection: photoSelection,
        progress: photoProgress,
        maxPhotos: (8 - existingImages).clamp(0, 8).toInt(),
      ),
      fieldGap: 9,
      saveDraft: (p == null || resumingDraft) && api.canOpenOffline
          ? (fields) => api.saveListingDraft(scope, {
                'submission_key': submission,
                'fields': fields,
                if (savedListingId != null) 'listing_id': savedListingId,
                'uploaded_image_count': uploadedImageCount,
              })
          : null,
      fields: [
        Field(
          'listing_type',
          'What are you offering?',
          initial: '${initial['listing_type'] ?? 'product'}',
          options: const {'product': 'Product', 'service': 'Service'},
        ),
        Field(
          'category',
          'Category',
          initial: '${initial['category'] ?? ''}',
          required: false,
          max: 60,
        ),
        Field('title', 'Listing title', initial: '${initial['title'] ?? ''}'),
        Field(
          'description',
          'Description',
          initial: '${initial['description'] ?? ''}',
          required: true,
          max: 4000,
          lines: 4,
        ),
        Field(
          'trading_area',
          'Public trading area (optional)',
          initial: '${initial['trading_area'] ?? ''}',
          required: false,
          max: 100,
        ),
        Field(
          'latitude',
          'Approximate trading latitude (optional)',
          initial: '${initial['latitude'] ?? ''}',
          required: false,
        ),
        Field(
          'longitude',
          'Approximate trading longitude (optional)',
          initial: '${initial['longitude'] ?? ''}',
          required: false,
        ),
        Field(
          'price',
          'Price per item',
          initial: '${initial['price'] ?? ''}',
          type: const TextInputType.numberWithOptions(decimal: true),
          validate: (v) => RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(v)
              ? null
              : 'Enter an amount with up to two decimals',
        ),
        Field(
          'currency',
          'Currency',
          initial: initialCurrency ??
              (currencies.isEmpty ? '' : currencies.keys.first),
          options: currencies,
        ),
        Field(
          'stock',
          'Available quantity / booking slots',
          initial: '${initial['stock'] ?? 1}',
          type: TextInputType.number,
          validate: (v) => int.tryParse(v) != null && int.parse(v) >= 0
              ? null
              : 'Enter a whole number, 0 or more',
        ),
        Field(
          'is_published',
          'Visibility',
          initial: '${initial['is_published'] ?? false}',
          options: const {
            'false': 'Draft · only you',
            'true': 'Published · marketplace',
          },
        ),
      ],
      save: (d) async {
        final savedListing = obj(
          await api.request(
            'marketplace/listings/${p == null ? '' : '${p['id']}/'}',
            method: p == null ? 'POST' : 'PATCH',
            replayable: p == null && photoSelection.value.isEmpty,
            data: {
              ...d,
              if (p == null) 'submission_key': submission,
              if (business != null) 'business': business['id'],
              'latitude':
                  '${d['latitude']}'.trim().isEmpty ? null : d['latitude'],
              'longitude':
                  '${d['longitude']}'.trim().isEmpty ? null : d['longitude'],
              'stock': int.parse(d['stock']),
              'is_published': d['is_published'] == 'true',
            },
          ),
        );
        final listingId =
            '${p?['id'] ?? savedListing['id'] ?? savedListingId ?? ''}';
        if (listingId.isNotEmpty) savedListingId = listingId;
        uploadedImageCount =
            (savedListing['images'] as List?)?.length ?? uploadedImageCount;
        if (photoSelection.value.isNotEmpty && listingId.isEmpty) {
          throw ApiException(
            'The listing was saved, but its photo upload could not start. Reopen the listing and add photos.',
          );
        }
        if (api.canOpenOffline && (p == null || resumingDraft)) {
          await api.saveListingDraft(scope, {
            'submission_key': submission,
            'fields': d,
            if (savedListingId != null) 'listing_id': savedListingId,
            'uploaded_image_count': uploadedImageCount,
          });
        }
        for (final file in List<XFile>.of(photoSelection.value)) {
          try {
            final bytes = await file.readAsBytes();
            final uploaded = obj(
              await api.upload(
                'marketplace/listings/$listingId/images/',
                bytes,
                file.name,
                marketplaceImageMimeType(file, bytes),
                field: 'image',
                responseTimeout: const Duration(seconds: 90),
                onProgress: (value) => photoProgress.value = value,
              ),
            );
            // A successful HTTP response is not enough: the API must confirm
            // that it created an image record for this exact listing.
            final imageId = '${uploaded['id'] ?? ''}';
            final imagePath = '${uploaded['path'] ?? ''}';
            if (imageId.isEmpty ||
                imagePath !=
                    'marketplace/listings/$listingId/images/$imageId/') {
              throw ApiException(
                'The listing was saved, but the server did not confirm the photo. Your photo is still selected; retry the upload.',
              );
            }
            debugPrint('LISTING_IMAGE_UPLOAD_VERIFIED: $imageId');
          } finally {
            photoProgress.value = null;
          }
          photoSelection.value = photoSelection.value
              .where((item) => item.path != file.path)
              .toList();
          uploadedImageCount = (uploadedImageCount + 1).clamp(0, 8).toInt();
          if (api.canOpenOffline && (p == null || resumingDraft)) {
            await api.saveListingDraft(scope, {
              'submission_key': submission,
              'fields': d,
              if (savedListingId != null) 'listing_id': savedListingId,
              'uploaded_image_count': uploadedImageCount,
            });
          }
        }
        if ((p == null || resumingDraft) && api.canOpenOffline) {
          try {
            await api.removeListingDraft(scope);
          } catch (_) {
            // The same submission key will recover the listing after a retry.
          }
        }
      },
    );
  } finally {
    photoSelection.dispose();
    photoProgress.dispose();
  }
}

class MarketPage extends StatefulWidget {
  const MarketPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<MarketPage> createState() => _MarketState();
}

class _MarketState extends State<MarketPage> {
  String query = '', area = '', lat = '', lon = '';
  bool inStock = false;
  List<Json> businesses = [];
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String get searchPath => Uri(
        path: 'marketplace/listings/',
        queryParameters: {
          if (query.isNotEmpty) 'q': query,
          if (inStock) 'available': 'true',
          if (area.isNotEmpty) 'area': area,
          if (lat.isNotEmpty) 'lat': lat,
          if (lon.isNotEmpty) 'lon': lon,
        },
      ).toString();

  @override
  void initState() {
    super.initState();
    widget.api.allCountries().then((_) {
      if (mounted) setState(() {});
    }).catchError((_) {});
    loadBusinesses();
  }

  final list = GlobalKey<PageListState>();

  Future<void> loadBusinesses() async {
    try {
      final data = rows(await widget.api.request('businesses/'));
      if (mounted) {
        setState(
          () => businesses =
              data.where((b) => b['is_published'] == true).toList(),
        );
      }
    } catch (_) {
      // Listings remain available when storefront discovery is offline.
    }
  }

  Future<void> toggleBusinessFollow(Json business) async {
    final following = business['is_following'] == true;
    await widget.api.request(
      'businesses/${business['id']}/follow/',
      method: following ? 'DELETE' : 'POST',
    );
    await loadBusinesses();
  }

  @override
  Widget build(BuildContext c) => Stack(
        children: [
          PageList(
            key: list,
            api: widget.api,
            path: searchPath,
            cacheOnPhone: true,
            publicCacheOnly: true,
            cacheFilter: (item) =>
                item['is_published'] == true &&
                item['owner'] != widget.api.userId,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 76),
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (businesses.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: EchoSpace.xs),
                    child: Text(
                      'Businesses to follow',
                      style: Theme.of(c).textTheme.titleMedium,
                    ),
                  ),
                  SizedBox(
                    height: 126,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: businesses.length,
                      separatorBuilder: (_, __) =>
                          const SizedBox(width: EchoSpace.sm),
                      itemBuilder: (context, index) {
                        final business = businesses[index];
                        final logo = '${business['logo_path'] ?? ''}';
                        return SizedBox(
                          width: 154,
                          child: Card(
                            margin: EdgeInsets.zero,
                            child: Padding(
                              padding: const EdgeInsets.all(EchoSpace.sm),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 18,
                                        backgroundColor: Theme.of(
                                          c,
                                        ).colorScheme.surfaceContainerHighest,
                                        child: logo.isEmpty
                                            ? const Icon(Icons.storefront,
                                                size: 18)
                                            : ClipOval(
                                                child: _MarketImage(
                                                  api: widget.api,
                                                  path: logo,
                                                  width: 36,
                                                  height: 36,
                                                ),
                                              ),
                                      ),
                                      const SizedBox(width: EchoSpace.xs),
                                      Expanded(
                                        child: Text(
                                          '${business['name']}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style:
                                              Theme.of(c).textTheme.labelLarge,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Spacer(),
                                  Text(
                                    '${business['follower_count'] ?? 0} followers',
                                    style: Theme.of(c).textTheme.labelSmall,
                                  ),
                                  SizedBox(
                                    height: 30,
                                    child: TextButton(
                                      onPressed:
                                          business['owner'] == widget.api.userId
                                              ? null
                                              : () => attempt(
                                                    c,
                                                    () => toggleBusinessFollow(
                                                        business),
                                                  ),
                                      child: Text(
                                        business['is_following'] == true
                                            ? 'Following'
                                            : 'Follow',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
                TextField(
                  controller: search,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: tr(c, 'Search items'),
                    prefixIcon: const Icon(Icons.storefront_outlined),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: EchoSpace.md,
                    ),
                    suffixIcon: IconButton(
                      tooltip: tr(c, 'Search marketplace'),
                      icon: const Icon(Icons.search),
                      onPressed: () =>
                          setState(() => query = search.text.trim()),
                    ),
                  ),
                  onSubmitted: (v) => setState(() => query = v.trim()),
                ),
                Wrap(
                  spacing: EchoSpace.sm,
                  children: [
                    FilterChip(
                      label: const EchoLabel('In stock only'),
                      selected: inStock,
                      onSelected: (v) => setState(() => inStock = v),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.location_on_outlined, size: 18),
                      label: Text(
                        lat.isNotEmpty
                            ? tr(c, 'Nearest first')
                            : area.isNotEmpty
                                ? area
                                : tr(c, 'Choose trading area'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () async {
                        await edit(
                          c,
                          title: 'Search location',
                          description:
                              'Enter a public area name to filter, or both approximate coordinates to sort by distance. No device location is collected. Clear all fields to show all listings.',
                          fields: [
                            Field(
                              'area',
                              'Area name',
                              initial: area,
                              required: false,
                            ),
                            Field(
                              'lat',
                              'Latitude (optional)',
                              initial: lat,
                              required: false,
                            ),
                            Field(
                              'lon',
                              'Longitude (optional)',
                              initial: lon,
                              required: false,
                            ),
                          ],
                          save: (d) async {
                            final a = '${d['lat']}'.trim(),
                                b = '${d['lon']}'.trim();
                            if (a.isNotEmpty || b.isNotEmpty) {
                              final x = double.tryParse(a),
                                  y = double.tryParse(b);
                              if (x == null ||
                                  y == null ||
                                  !x.isFinite ||
                                  !y.isFinite ||
                                  x.abs() > 90 ||
                                  y.abs() > 180)
                                throw ApiException(
                                  'Enter valid coordinates together.',
                                );
                            }
                            setState(() {
                              area = '${d['area']}'.trim();
                              lat = a;
                              lon = b;
                            });
                          },
                        );
                      },
                    ),
                  ],
                ),
                if (lat.isNotEmpty)
                  const Text(
                    'Distances are approximate. Listings without a location appear afterward.',
                  ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: EchoSpace.sm,
                    children: [
                      TextButton.icon(
                        onPressed: () => go(c, BusinessesPage(api: widget.api)),
                        icon: const Icon(Icons.storefront_outlined, size: 18),
                        label: const EchoLabel('Businesses'),
                      ),
                      TextButton.icon(
                        onPressed: () => go(c, OrdersPage(api: widget.api)),
                        icon: const Icon(Icons.receipt_long_outlined, size: 18),
                        label: const EchoLabel('Orders'),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: const EchoLabel('Marketplace appeals'),
                        onPressed: () =>
                            go(c, MarketplaceAppealsPage(api: widget.api)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            empty: 'Your local marketplace',
            hint: 'Create a listing to offer something to your community.',
            tile: (p, reload) => Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Card(
                margin: const EdgeInsets.only(bottom: EchoSpace.sm),
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side:
                      BorderSide(color: Theme.of(c).colorScheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (p['images'] is List && (p['images'] as List).isNotEmpty)
                      SizedBox(
                        height: 172,
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(
                            EchoSpace.md,
                            EchoSpace.md,
                            EchoSpace.md,
                            0,
                          ),
                          scrollDirection: Axis.horizontal,
                          itemCount: (p['images'] as List).length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: EchoSpace.sm),
                          itemBuilder: (context, index) {
                            final image = obj((p['images'] as List)[index]);
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: _MarketImage(
                                api: widget.api,
                                path: '${image['path']}',
                                width: 224,
                                height: 160,
                                fit: BoxFit.cover,
                              ),
                            );
                          },
                        ),
                      ),
                    ListTile(
                      onLongPress: () =>
                          remindAbout(c, widget.api, 'listing', p['id']),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: EchoSpace.md,
                        vertical: 10,
                      ),
                      leading: Container(
                        padding: const EdgeInsets.all(EchoSpace.sm),
                        decoration: BoxDecoration(
                          color: Theme.of(c).colorScheme.tertiaryContainer,
                          borderRadius: BorderRadius.circular(EchoSpace.md),
                        ),
                        child: Icon(
                          Icons.shopping_bag_outlined,
                          color: Theme.of(c).colorScheme.onTertiaryContainer,
                        ),
                      ),
                      title: Text(
                        '${p['title']}',
                        style: Theme.of(c).textTheme.titleMedium,
                      ),
                      subtitle: Text(
                        '${p['listing_type'] == 'service' ? 'Service' : 'Product'}${p['category'] == null || p['category'] == '' ? '' : ' · ${p['category']}'}\n${widget.api.currency(p['currency'])} ${p['price']} · ${p['stock']} available${p['trading_area'] == null || p['trading_area'] == '' ? '' : ' · ${p['trading_area']}'}${p['distance_km'] != null ? ' · ~${(p['distance_km'] as num).toStringAsFixed(1)} km' : ''}${p['is_published'] == true ? '' : ' · Draft'}',
                      ),
                      onTap: () async {
                        await go(c, ListingPage(api: widget.api, id: p['id']));
                        reload();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          PositionedDirectional(
            end: EchoSpace.lg,
            bottom: EchoSpace.lg,
            child: EchoPrimaryAction(
              label: 'Sell something',
              icon: Icons.add,
              showLabel: MediaQuery.textScalerOf(c).scale(14) <= 21,
              onPressed: () => attempt(c, () async {
                if (await listingForm(c, widget.api))
                  list.currentState?.reload();
              }),
            ),
          ),
        ],
      );
}

class ListingPage extends StatefulWidget {
  const ListingPage({super.key, required this.api, required this.id});
  final SankofaApi api;
  final String id;
  @override
  State<ListingPage> createState() => _ListingState();
}

class _ListingState extends State<ListingPage> {
  Json? p;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final d = obj(
        await widget.api.request('marketplace/listings/${widget.id}/'),
      );
      if (mounted)
        setState(() {
          p = d;
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> addPhotos() async {
    final existing = (p?['images'] as List?)?.length ?? 0;
    if (existing >= 8) {
      notice(context, 'This listing already has the maximum of 8 photos.');
      return;
    }
    final files = await ImagePicker().pickMultiImage(
      imageQuality: 85,
      maxWidth: 1600,
    );
    for (final file in files.take(8 - existing)) {
      final bytes = await file.readAsBytes();
      final uploaded = obj(
        await widget.api.upload(
          'marketplace/listings/${widget.id}/images/',
          bytes,
          file.name,
          marketplaceImageMimeType(file, bytes),
          field: 'image',
          responseTimeout: const Duration(seconds: 90),
        ),
      );
      final imageId = '${uploaded['id'] ?? ''}';
      final imagePath = '${uploaded['path'] ?? ''}';
      if (imageId.isEmpty ||
          imagePath != 'marketplace/listings/${widget.id}/images/$imageId/') {
        throw ApiException(
          'The server did not confirm this listing photo. Please retry.',
        );
      }
    }
    if (files.isNotEmpty) await load();
  }

  Future<void> order() async {
    final key = const Uuid().v4();
    String? quantity;
    final ok = await edit(
      context,
      title: 'Request an order',
      action: 'Place order request',
      description:
          '${p!['title']} · ${widget.api.currency(p!['currency'])} ${p!['price']} ${p!['listing_type'] == 'service' ? 'per service booking' : 'each'}. This reserves availability. No payment is taken. The seller must accept.',
      fields: [
        Field(
          'quantity',
          p!['listing_type'] == 'service'
              ? 'Number of sessions / slots'
              : 'Quantity',
          initial: '1',
          type: TextInputType.number,
          validate: (v) => int.tryParse(v) != null &&
                  int.parse(v) > 0 &&
                  int.parse(v) <= 1000
              ? null
              : 'Choose 1–1000',
        ),
      ],
      save: (d) async {
        quantity ??= d['quantity'];
        if (quantity != d['quantity'])
          throw ApiException(
            'An order may already have been submitted. Check Orders before changing the quantity.',
          );
        await widget.api.request(
          'orders/',
          method: 'POST',
          data: {
            'listing': widget.id,
            'quantity': int.parse(d['quantity']),
            'idempotency_key': key,
          },
        );
      },
    );
    if (ok && mounted) {
      notice(context, 'Order requested. Track it in Orders.');
      await load();
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
        title: 'Listing',
        child: p == null
            ? Center(
                child: error == null
                    ? const CircularProgressIndicator()
                    : TextButton(onPressed: load, child: Text(error!)),
              )
            : ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  if (p!['images'] is List && (p!['images'] as List).isNotEmpty)
                    SizedBox(
                      height: 220,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: (p!['images'] as List).length,
                        separatorBuilder: (_, __) =>
                            const SizedBox(width: EchoSpace.sm),
                        itemBuilder: (context, index) {
                          final image = obj((p!['images'] as List)[index]);
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: _MarketImage(
                              api: widget.api,
                              path: '${image['path']}',
                              width: 260,
                              height: 220,
                              fit: BoxFit.cover,
                            ),
                          );
                        },
                      ),
                    )
                  else
                    Container(
                      height: 140,
                      decoration: BoxDecoration(
                        color: Theme.of(c).colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Icon(
                        Icons.storefront_outlined,
                        size: 64,
                        color: Theme.of(c).colorScheme.onTertiaryContainer,
                      ),
                    ),
                  const SizedBox(height: 24),
                  if (p!['business_name'] != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: EchoSpace.xs),
                      child: Text('Sold by ${p!['business_name']}'),
                    ),
                  if (p!['seller_rating']?['average'] != null)
                    Text(
                      'Seller rating: ${p!['seller_rating']['average']} / 5 · ${p!['seller_rating']['buyers']} buyers',
                    ),
                  const SizedBox(height: EchoSpace.sm),
                  Wrap(
                    spacing: EchoSpace.xs,
                    children: [
                      Chip(
                        label: Text(
                          p!['listing_type'] == 'service'
                              ? 'Service'
                              : 'Product',
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      if ('${p!['category'] ?? ''}'.isNotEmpty)
                        Chip(
                          label: Text('${p!['category']}'),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  Text(
                    '${p!['title']}',
                    style: Theme.of(c).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: EchoSpace.xs),
                  Text(
                    '${widget.api.currency(p!['currency'])} ${p!['price']}',
                    style: TextStyle(
                      fontSize: 24,
                      color: Theme.of(c).colorScheme.secondary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('${p!['description']}',
                      style: const TextStyle(height: 1.6)),
                  const SizedBox(height: 16),
                  Text(
                    p!['listing_type'] == 'service'
                        ? '${p!['stock']} booking slots available'
                        : '${p!['stock']} in stock',
                  ),
                  if ('${p!['trading_area'] ?? ''}'.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: EchoSpace.xs),
                      child: Text('${p!['trading_area']}'),
                    ),
                  const SizedBox(height: 24),
                  if (p!['owner'] == widget.api.userId) ...[
                    OutlinedButton.icon(
                      onPressed: () => attempt(c, addPhotos),
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: Text(
                        'Add photos · ${(p!['images'] as List?)?.length ?? 0}/8',
                      ),
                    ),
                    FilledButton(
                      onPressed: () => attempt(c, () async {
                        if (await listingForm(c, widget.api, p)) await load();
                      }),
                      child: const Text('Edit listing'),
                    ),
                    TextButton(
                      onPressed: () async {
                        if (await confirm(
                              c,
                              'Remove listing?',
                              'Existing orders remain in your history.',
                            ) &&
                            c.mounted)
                          await attempt(c, () async {
                            await widget.api.request(
                              'marketplace/listings/${widget.id}/',
                              method: 'DELETE',
                            );
                            if (c.mounted) Navigator.pop(c);
                          });
                      },
                      child: const Text('Remove listing'),
                    ),
                  ] else ...[
                    FilledButton(
                      onPressed: p!['stock'] > 0 && p!['is_published'] == true
                          ? order
                          : null,
                      child: Text(
                        p!['stock'] > 0 ? 'Request order' : 'Out of stock',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () =>
                          go(c, PersonPage(api: widget.api, id: p!['owner'])),
                      child: const Text('View seller'),
                    ),
                    TextButton(
                      onPressed: () =>
                          report(c, widget.api, 'listing', widget.id),
                      child: const Text('Report listing'),
                    ),
                  ],
                ],
              ),
      );
}

class OrdersPage extends StatelessWidget {
  const OrdersPage({super.key, required this.api, this.orderId});
  final SankofaApi api;
  final String? orderId;
  @override
  Widget build(BuildContext c) => Frame(
        title: orderId == null ? 'Orders' : 'Order details',
        child: PageList(
          api: api,
          path: orderId == null ? 'orders/' : 'orders/$orderId/',
          singleItem: orderId != null,
          empty: 'No orders yet',
          hint: 'Your purchases and sales will appear here.',
          header: const Note(
            'Order requests reserve stock. Payments are not processed in the app yet.',
          ),
          tile: (o, reload) => Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${o['listing_title'] ?? 'Order'}',
                    style: Theme.of(c).textTheme.titleMedium,
                  ),
                  Text(
                    '${o['buyer'] == api.userId ? 'Purchase' : 'Sale'} · ${o['status']}',
                  ),
                  Text(
                    '${o['quantity']} items · ${api.currency(o['currency'])} ${o['total']}',
                  ),
                  Text(dateLabel(o['created_at'])),
                  Wrap(
                    children: [
                      if (o['stars'] != null) Text('Rated ${o['stars']} / 5'),
                      if (o['status'] == 'completed' &&
                          o['buyer'] == api.userId &&
                          o['stars'] == null)
                        TextButton(
                          onPressed: () async {
                            final saved = await edit(
                              c,
                              title: 'Rate this seller',
                              action: 'Submit rating',
                              fields: const [
                                Field(
                                  'stars',
                                  'Your rating',
                                  options: {
                                    '1': '1 · Very poor',
                                    '2': '2 · Poor',
                                    '3': '3 · Fair',
                                    '4': '4 · Good',
                                    '5': '5 · Excellent',
                                  },
                                ),
                              ],
                              save: (d) async {
                                await api.request(
                                  'orders/${o['id']}/rate/',
                                  method: 'POST',
                                  data: {'stars': int.parse(d['stars'])},
                                );
                              },
                            );
                            if (saved) reload();
                          },
                          child: const Text('Rate seller'),
                        ),
                      for (final status in [
                        if (o['status'] == 'pending' &&
                            o['seller'] == api.userId)
                          'accepted',
                        if (o['status'] == 'accepted' &&
                            o['buyer'] == api.userId)
                          'completed',
                        if (['pending', 'accepted'].contains(o['status']))
                          'cancelled',
                      ])
                        TextButton(
                          onPressed: () async {
                            if (await confirm(
                                  c,
                                  '${{
                                    'accepted': 'Accept order',
                                    'completed': 'Confirm receipt',
                                    'cancelled': 'Cancel order'
                                  }[status]}?',
                                  status == 'completed'
                                      ? 'Confirm only after you have received your items.'
                                      : status == 'cancelled'
                                          ? 'The reserved stock becomes available again.'
                                          : 'You agree to fulfil this order.',
                                ) &&
                                c.mounted)
                              await attempt(c, () async {
                                await api.request(
                                  'orders/${o['id']}/transition/',
                                  method: 'POST',
                                  data: {'status': status},
                                );
                                reload();
                              });
                          },
                          child: Text(
                            '${{
                              'accepted': 'Accept',
                              'completed': 'Received',
                              'cancelled': 'Cancel'
                            }[status]}',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class BusinessesPage extends StatefulWidget {
  const BusinessesPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<BusinessesPage> createState() => _BusinessState();
}

class _BusinessState extends State<BusinessesPage> {
  final list = GlobalKey<PageListState>();
  Future<void> form([Json? b]) async {
    if (await edit(
      context,
      title: b == null ? 'Create business' : 'Edit business',
      fields: [
        Field('name', 'Business name', initial: '${b?['name'] ?? ''}'),
        Field(
          'description',
          'About your business',
          initial: '${b?['description'] ?? ''}',
          required: false,
          lines: 5,
          max: 2000,
        ),
        Field(
          'category',
          'Business category',
          initial: '${b?['category'] ?? ''}',
          required: false,
          max: 60,
        ),
        Field(
          'phone',
          'Business phone',
          initial: '${b?['phone'] ?? ''}',
          required: false,
          max: 24,
        ),
        Field(
          'email',
          'Business email',
          initial: '${b?['email'] ?? ''}',
          required: false,
        ),
        Field(
          'website',
          'Website',
          initial: '${b?['website'] ?? ''}',
          required: false,
        ),
        Field(
          'location',
          'Business location',
          initial: '${b?['location'] ?? ''}',
          required: false,
          max: 120,
        ),
        Field(
          'is_published',
          'Visibility',
          initial: '${b?['is_published'] ?? false}',
          options: const {'false': 'Draft', 'true': 'Published'},
        ),
      ],
      save: (d) async {
        await widget.api.request(
          'businesses/${b == null ? '' : '${b['id']}/'}',
          method: b == null ? 'POST' : 'PATCH',
          data: {...d, 'is_published': d['is_published'] == 'true'},
        );
      },
    )) list.currentState?.reload();
  }

  @override
  Widget build(BuildContext c) => Frame(
        title: 'Businesses',
        fab: FloatingActionButton.extended(
          heroTag: 'echo-market-business-add-fab',
          onPressed: () => form(),
          icon: const Icon(Icons.add),
          label: const Text('Add business'),
        ),
        child: PageList(
          key: list,
          api: widget.api,
          path: 'businesses/',
          tile: (b, reload) => Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if ('${b['cover_path'] ?? ''}'.isNotEmpty)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: _MarketImage(
                        api: widget.api,
                        path: '${b['cover_path']}',
                        height: 100,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: Theme.of(
                          c,
                        ).colorScheme.surfaceContainerHighest,
                        child: '${b['logo_path'] ?? ''}'.isEmpty
                            ? const Icon(Icons.storefront)
                            : ClipOval(
                                child: _MarketImage(
                                  api: widget.api,
                                  path: '${b['logo_path']}',
                                  width: 48,
                                  height: 48,
                                ),
                              ),
                      ),
                      const SizedBox(width: EchoSpace.md),
                      Expanded(
                        child: Text(
                          '${b['name']}',
                          style: Theme.of(c).textTheme.titleLarge,
                        ),
                      ),
                    ],
                  ),
                  if (b['category'] != null && '${b['category']}'.isNotEmpty)
                    Text('${b['category']}'),
                  if (b['location'] != null && '${b['location']}'.isNotEmpty)
                    Text('${b['location']}'),
                  if (b['phone'] != null && '${b['phone']}'.isNotEmpty)
                    Text('Phone: ${b['phone']}'),
                  if (b['email'] != null && '${b['email']}'.isNotEmpty)
                    Text('Email: ${b['email']}'),
                  if (b['website'] != null && '${b['website']}'.isNotEmpty)
                    Text('Website: ${b['website']}'),
                  if (b['rating']?['average'] != null)
                    Text('Business rating: ${b['rating']['average']} / 5'),
                  if (b['owner'] == widget.api.userId &&
                      b['is_published'] == true)
                    TextButton.icon(
                      onPressed: () => attempt(c, () async {
                        await listingForm(c, widget.api, null, b);
                      }),
                      icon: const Icon(Icons.storefront),
                      label: const Text('Post to marketplace'),
                    ),
                  if (b['is_verified'] == true)
                    const Chip(label: Text('Verified')),
                  const SizedBox(height: EchoSpace.sm),
                  Text('${b['description']}'),
                  if (b['owner'] != widget.api.userId)
                    TextButton.icon(
                      onPressed: () => attempt(c, () async {
                        await widget.api.request(
                          'businesses/${b['id']}/follow/',
                          method: b['is_following'] == true ? 'DELETE' : 'POST',
                        );
                        reload();
                      }),
                      icon: Icon(
                        b['is_following'] == true ? Icons.check : Icons.add,
                      ),
                      label: Text(
                        b['is_following'] == true
                            ? 'Following · ${b['follower_count'] ?? 0}'
                            : 'Follow · ${b['follower_count'] ?? 0}',
                      ),
                    ),
                  if (b['owner'] == widget.api.userId)
                    Wrap(
                      children: [
                        TextButton.icon(
                          onPressed: () => attempt(c, () async {
                            final file = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              imageQuality: 85,
                              maxWidth: 1600,
                            );
                            if (file == null) return;
                            final bytes = await file.readAsBytes();
                            await widget.api.upload(
                              'businesses/${b['id']}/media/',
                              bytes,
                              file.name,
                              marketplaceImageMimeType(file, bytes),
                              fields: {'kind': 'logo'},
                            );
                            reload();
                          }),
                          icon: const Icon(Icons.add_a_photo_outlined),
                          label: const Text('Upload logo'),
                        ),
                        TextButton.icon(
                          onPressed: () => attempt(c, () async {
                            final file = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              imageQuality: 85,
                              maxWidth: 1600,
                            );
                            if (file == null) return;
                            final bytes = await file.readAsBytes();
                            await widget.api.upload(
                              'businesses/${b['id']}/media/',
                              bytes,
                              file.name,
                              marketplaceImageMimeType(file, bytes),
                              fields: {'kind': 'cover'},
                            );
                            reload();
                          }),
                          icon: const Icon(Icons.panorama_outlined),
                          label: const Text('Upload cover'),
                        ),
                        TextButton(
                          onPressed: () => form(b),
                          child: Text(
                            b['is_published'] == true
                                ? 'Edit published business'
                                : 'Edit draft',
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            if (await confirm(
                                  c,
                                  'Delete business?',
                                  'This business profile will be removed.',
                                ) &&
                                c.mounted)
                              await attempt(c, () async {
                                await widget.api.request(
                                  'businesses/${b['id']}/',
                                  method: 'DELETE',
                                );
                                reload();
                              });
                          },
                          child: const Text('Delete'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}

class MarketplaceAppealsPage extends StatefulWidget {
  const MarketplaceAppealsPage({super.key, required this.api, this.appealId});
  final SankofaApi api;
  final String? appealId;
  @override
  State<MarketplaceAppealsPage> createState() => _MarketplaceAppealsState();
}

class _MarketplaceAppealsState extends State<MarketplaceAppealsPage> {
  final list = GlobalKey<PageListState>();
  @override
  Widget build(BuildContext c) => Frame(
        title:
            widget.appealId == null ? 'Marketplace appeals' : 'Appeal decision',
        fab: widget.appealId == null
            ? FloatingActionButton.extended(
                heroTag: 'echo-market-appeal-fab',
                label: const Text('Request review'),
                icon: const Icon(Icons.rate_review_outlined),
                onPressed: () async {
                  final sent = await edit(
                    c,
                    title: 'Appeal posting restriction',
                    description:
                        'Explain why your restriction should be reviewed and what you have corrected. Do not include passwords, private customer information or payment details. A reviewer will record a decision here.',
                    fields: const [
                      Field('reason', 'Reason for appeal', max: 2000, lines: 5),
                    ],
                    save: (d) => widget.api.request(
                      'marketplace/listings/appeals/',
                      method: 'POST',
                      data: d,
                    ),
                  );
                  if (sent) await list.currentState?.reload();
                },
              )
            : null,
        child: PageList(
          key: list,
          api: widget.api,
          path: widget.appealId == null
              ? 'marketplace/listings/appeals/'
              : 'marketplace/listings/appeals/?id=${widget.appealId}',
          empty: 'No appeals yet',
          hint:
              'Posting is paused at 2 stars or below from at least 3 buyers. You may request a review. Approval restores posting; old listings remain drafts. Ratings remain visible, and new purchases are monitored again.',
          tile: (item, _) => Card(
            child: ListTile(
              title: Text('${item['status']}'),
              subtitle:
                  Text('${item['reason']}\n\n${item['review_reason'] ?? ''}'),
            ),
          ),
        ),
      );
}
