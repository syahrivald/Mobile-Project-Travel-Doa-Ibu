/// Model data dari REST API backend. Nama field mengikuti JSON Laravel.
library;

class Paginated<T> {
  Paginated({required this.items, required this.currentPage, required this.lastPage, required this.total,
  });

  factory Paginated.fromJson(Map<String, dynamic> json, T Function(Map<String, dynamic>) fromItem,
  ) {
    final meta = json['meta'] as Map<String, dynamic>? ?? const {};
    return Paginated(
      items: (json['data'] as List).cast<Map<String, dynamic>>().map(fromItem).toList(),
      currentPage: meta['current_page'] as int? ?? 1,
      lastPage: meta['last_page'] as int? ?? 1,
      total: meta['total'] as int? ?? 0,
    );
  }

  final List<T> items;
  final int currentPage;
  final int lastPage;
  final int total;

  bool get hasMore => currentPage < lastPage;
}

class PackageCategory {
  PackageCategory({
    required this.id,
    required this.name,
    required this.slug,
    this.description,
    this.icon,
    this.heroImage,
    this.packagesCount,
  });

  factory PackageCategory.fromJson(Map<String, dynamic> json) => PackageCategory(
        id: json['id'] as int,
        name: json['name'] as String,
        slug: json['slug'] as String,
        description: json['description'] as String?,
        icon: json['icon'] as String?,
        heroImage: json['hero_image'] as String?,
        packagesCount: json['packages_count'] as int?,
      );

  final int id;
  final String name;
  final String slug;
  final String? description;
  final String? icon;
  final String? heroImage;
  final int? packagesCount;
}

class ItineraryDay {
  ItineraryDay({required this.dayNumber, required this.title, this.description, this.meals,
  });

  factory ItineraryDay.fromJson(Map<String, dynamic> json) => ItineraryDay(
        dayNumber: json['day_number'] as int,
        title: json['title'] as String,
        description: json['description'] as String?,
        meals: json['meals'] as String?,
      );

  final int dayNumber;
  final String title;
  final String? description;
  final String? meals;
}

class PackageFeatureItem {
  PackageFeatureItem({required this.title, this.icon, this.description});

  factory PackageFeatureItem.fromJson(Map<String, dynamic> json) => PackageFeatureItem(
        title: json['title'] as String? ?? '',
        icon: json['icon'] as String?,
        description: json['description'] as String?,
      );

  final String title;
  final String? icon;
  final String? description;
}

class OutlineItem {
  OutlineItem({required this.text, this.items = const []});

  factory OutlineItem.fromJson(Map<String, dynamic> json) => OutlineItem(
        text: json['text'] as String? ?? '',
        items: (json['items'] as List?)?.map((e) => '$e').toList() ?? const [],
      );

  final String text;
  final List<String> items;

  Map<String, dynamic> toJson() => {
        'text': text,
        'items': items};
}

class DepartureGroupItem {
  DepartureGroupItem({
    required this.id,
    required this.name,
    this.departureDate,
    this.returnDate,
    this.price,
    this.quota,
    this.remainingQuota,
    this.isFull = false,
    this.airlines = const [],
    this.airlinesConfirmed = false,
    this.hotels = const [],
    this.hotelsConfirmed = false,
    this.accommodationUpdatedAt,
  });

  factory DepartureGroupItem.fromJson(Map<String, dynamic> json) => DepartureGroupItem(
        id: (json['id'] as num?)?.toInt() ?? 0,
        name: json['name'] as String? ?? '',
        departureDate: json['departure_date'] != null ? DateTime.tryParse(json['departure_date'] as String) : null,
        returnDate: json['return_date'] != null ? DateTime.tryParse(json['return_date'] as String) : null,
        price: (json['price'] as num?)?.toDouble(),
        quota: json['quota'] as int?,
        remainingQuota: json['remaining_quota'] as int?,
        isFull: json['is_full'] as bool? ?? false,
        airlines: (json['airlines'] as List?)?.map((e) => '$e').toList() ?? const [],
        airlinesConfirmed: json['airlines_confirmed'] as bool? ?? false,
        hotels: (json['hotels'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(OutlineItem.fromJson)
                .toList() ??
            const [],
        hotelsConfirmed: json['hotels_confirmed'] as bool? ?? false,
        accommodationUpdatedAt: json['accommodation_updated_at'] as String?,
      );

  final int id;
  final String name;
  final DateTime? departureDate;
  final DateTime? returnDate;
  final double? price;
  final int? quota;
  final int? remainingQuota;
  final bool isFull;
  final List<String> airlines;
  final bool airlinesConfirmed;
  final List<OutlineItem> hotels;
  final bool hotelsConfirmed;
  final String? accommodationUpdatedAt;
}

class TravelPackage {
  TravelPackage({
    required this.id,
    required this.name,
    required this.slug,
    required this.formattedPrice,
    this.excerpt,
    this.duration,
    this.departureDate,
    this.startingPrice,
    this.quota,
    this.remainingQuota,
    this.isFull = false,
    this.isFeatured = false,
    this.image,
    this.category,
    this.description,
    this.airline,
    this.hotel,
    this.meals,
    this.pricing,
    this.importantNotes,
    this.departureGroups = const [],
    this.images = const [],
    this.itineraries = const [],
    this.features = const [],
    this.inclusions = const [],
    this.exclusions = const [],
    this.shareUrl,
    this.shareText,
  });

  factory TravelPackage.fromJson(Map<String, dynamic> json) => TravelPackage(
        id: json['id'] as int,
        name: json['name'] as String,
        slug: json['slug'] as String,
        formattedPrice: json['formatted_price'] as String? ?? 'Hubungi Kami',
        excerpt: json['excerpt'] as String?,
        duration: json['duration'] as String?,
        departureDate: json['departure_date'] != null ? DateTime.tryParse(json['departure_date'] as String) : null,
        startingPrice: (json['starting_price'] as num?)?.toDouble(),
        quota: json['quota'] as int?,
        remainingQuota: json['remaining_quota'] as int?,
        isFull: json['is_full'] as bool? ?? false,
        isFeatured: json['is_featured'] as bool? ?? false,
        image: json['image'] as String?,
        category: json['category'] is Map<String, dynamic>
            ? PackageCategory.fromJson(json['category'] as Map<String, dynamic>)
            : null,
        description: json['description'] as String?,
        airline: json['airline'] as String?,
        hotel: json['hotel'] as String?,
        meals: json['meals'] as String?,
        pricing: json['pricing'] is Map ? (json['pricing'] as Map).cast<String, dynamic>() : null,
        importantNotes: json['important_notes'] as String?,
        departureGroups: (json['departure_groups'] as List?)
                ?.cast<Map<String, dynamic>>()
                .map(DepartureGroupItem.fromJson)
                .toList() ??
            const [],
        images: (json['images'] as List?)?.map((e) => (e as Map)['url'] as String?).whereType<String>().toList() ?? const [],
        itineraries: (json['itineraries'] as List?)
                ?.cast<Map<String, dynamic>>()
                .map(ItineraryDay.fromJson)
                .toList() ??
            const [],
        features: (json['features'] as List?)
                ?.cast<Map<String, dynamic>>()
                .map(PackageFeatureItem.fromJson)
                .toList() ??
            const [],
        inclusions: (json['inclusions'] as List?)?.map((e) => '$e').toList() ?? const [],
        exclusions: (json['exclusions'] as List?)?.map((e) => '$e').toList() ?? const [],
        shareUrl: json['share_url'] as String?,
        shareText: json['share_text'] as String?,
      );

  final int id;
  final String name;
  final String slug;
  final String formattedPrice;
  final String? excerpt;
  final String? duration;
  final DateTime? departureDate;
  final double? startingPrice;
  final int? quota;
  final int? remainingQuota;
  final bool isFull;
  final bool isFeatured;
  final String? image;
  final PackageCategory? category;

  // Hanya terisi dari endpoint detail.
  final String? description;
  final String? airline;
  final String? hotel;
  final String? meals;
  final Map<String, dynamic>? pricing;
  final String? importantNotes;
  final List<DepartureGroupItem> departureGroups;
  final List<String> images;
  final List<ItineraryDay> itineraries;
  final List<PackageFeatureItem> features;
  final List<String> inclusions;
  final List<String> exclusions;

  /// Tautan & teks berbagi dari server (halaman paket di web).
  final String? shareUrl;
  final String? shareText;
}

class Testimonial {
  Testimonial({required this.id, required this.customerName, required this.content, this.rating, this.tripType, this.photo,
  });

  factory Testimonial.fromJson(Map<String, dynamic> json) => Testimonial(
        id: json['id'] as int,
        customerName: json['customer_name'] as String,
        content: json['content'] as String,
        rating: json['rating'] as int?,
        tripType: json['trip_type'] as String?,
        photo: json['customer_photo'] as String?,
      );

  final int id;
  final String customerName;
  final String content;
  final int? rating;
  final String? tripType;
  final String? photo;
}

class BlogPost {
  BlogPost({required this.id, required this.title, required this.slug, this.excerpt, this.content, this.image, this.publishedAt,
  });

  factory BlogPost.fromJson(Map<String, dynamic> json) => BlogPost(
        id: json['id'] as int,
        title: json['title'] as String,
        slug: json['slug'] as String,
        excerpt: json['excerpt'] as String?,
        content: json['content'] as String?,
        image: json['featured_image'] as String?,
        publishedAt: json['published_at'] != null ? DateTime.tryParse(json['published_at'] as String) : null,
      );

  final int id;
  final String title;
  final String slug;
  final String? excerpt;
  final String? content;
  final String? image;
  final DateTime? publishedAt;
}

class AppUser {
  AppUser({
    required this.id,
    required this.name,
    required this.email,
    required this.isAdmin,
    this.role = 'jemaah',
    this.roleLabel = 'Jemaah',
    this.phone,
  });

  factory AppUser.fromJson(Map<String, dynamic> json) {
    final rawRole = (json['role'] as String?)?.toLowerCase();
    final bool isAdminFlag = json['is_admin'] == true || rawRole == 'admin';
    final String normalizedRole = rawRole == 'admin' || isAdminFlag
        ? 'admin'
        : (rawRole == 'muthawwif' ? 'muthawwif' : 'jemaah');
    final String normalizedLabel = json['role_label'] as String? ??
        (normalizedRole == 'admin'
            ? 'Admin'
            : (normalizedRole == 'muthawwif' ? 'Muthawwif' : 'Jemaah'));

    return AppUser(
      id: json['id'] as int,
      name: json['name'] as String,
      email: json['email'] as String,
      isAdmin: isAdminFlag,
      role: normalizedRole,
      roleLabel: normalizedLabel,
      phone: json['phone'] as String?,
    );
  }

  final int id;
  final String name;
  final String email;
  final bool isAdmin;
  final String role;
  final String roleLabel;
  final String? phone;

  bool get isJemaah => role == 'jemaah' || role == 'user';
  bool get isMuthawwif => role == 'muthawwif';
  bool get isAdminRole => role == 'admin' || isAdmin;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'is_admin': isAdmin,
        'role': role,
        'role_label': roleLabel,
        if (phone != null) 'phone': phone,
      };
}

class Muthawwif {
  Muthawwif({
    required this.id,
    required this.name,
    this.phone,
    this.bio,
    this.specialization,
    this.languages = const [],
    this.yearsExperience,
    this.avatar,
  });

  factory Muthawwif.fromJson(Map<String, dynamic> json) => Muthawwif(
        id: json['id'] as int,
        name: json['name'] as String,
        phone: json['phone'] as String?,
        bio: json['bio'] as String?,
        specialization: json['specialization'] as String?,
        languages: (json['languages'] as List?)?.map((e) => '$e').toList() ?? const [],
        yearsExperience: json['years_experience'] as int?,
        avatar: json['avatar'] as String?,
      );

  final int id;
  final String name;
  final String? phone;
  final String? bio;
  final String? specialization;
  final List<String> languages;
  final int? yearsExperience;
  final String? avatar;
}

/// Data form pemesanan. Field & aturan sama dengan form /pemesanan di web.
class BookingRequest {
  BookingRequest({
    required this.packageCategoryId,
    required this.customerName,
    required this.customerWhatsapp,
    required this.customerEmail,
    required this.customerCity,
    required this.participants,
    this.packageId,
    this.departureGroupId,
    this.preferredDate,
    this.specialRequests,
    this.contactPreference = 'whatsapp',
    this.roomType,
    this.paymentType = 'full',
    this.nik,
    this.passportNumber,
    this.birthDate,
  });

  final int packageCategoryId;
  final int? packageId;
  final int? departureGroupId;
  final String customerName;
  final String customerWhatsapp; // format 08xxxxxxxxxx
  final String customerEmail;
  final String customerCity;
  final int participants;
  final DateTime? preferredDate;
  final String? specialRequests;
  final String contactPreference; // whatsapp | email | phone
  final String? roomType;
  final String paymentType;

  /// Identitas pemesan; dikirim sebagai kolom sendiri (bukan catatan bebas).
  final String? nik;
  final String? passportNumber;
  final DateTime? birthDate;

  Map<String, dynamic> toJson() => {
        'package_category_id': packageCategoryId,
        if (packageId != null) 'package_id': packageId,
        if (departureGroupId != null) 'departure_group_id': departureGroupId,
        if (roomType != null && roomType!.isNotEmpty) 'room_type': roomType,
        'payment_type': paymentType,
        if (nik != null && nik!.isNotEmpty) 'nik': nik,
        if (passportNumber != null && passportNumber!.isNotEmpty) 'passport_number': passportNumber,
        if (birthDate != null) 'birth_date': birthDate!.toIso8601String().substring(0, 10),
        'customer_name': customerName,
        'customer_whatsapp': customerWhatsapp,
        'customer_email': customerEmail,
        'customer_city': customerCity,
        'participants': participants,
        if (departureGroupId == null && preferredDate != null)
          'preferred_date': preferredDate!.toIso8601String().substring(0, 10),
        if (specialRequests != null) 'special_requests': specialRequests,
        'contact_preference': contactPreference,
        'terms_accepted': true,
      };
}
