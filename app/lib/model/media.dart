/// Pictures, diagrams and shaders a tutor message carries (DOCS-contract §8).
library;

import 'package:tutor/model/json.dart';

/// A Wikimedia picture with attribution (§8).
class Img {
  /// Creates the record.
  const new({
    required this.url,
    required this.title,
    required this.author,
    required this.licence,
    required this.pageUrl,
    this.licenceUrl,
    this.term,
    this.crop,
  });

  /// Parses an `IMG`.
  factory fromJson(Object? v) {
    final j = asJson(v, 'image');
    return Img(
      url: strOr(j, 'url') ?? '',
      title: str(j, 'title'),
      author: str(j, 'author'),
      licence: str(j, 'licence'),
      licenceUrl: strOr(j, 'licence_url'),
      pageUrl: str(j, 'page_url'),
      term: strOr(j, 'term'),
      crop: ImgCrop.parse(j['crop']),
    );
  }

  /// Only Commons' upload and thumbnail hosts are ever loaded.
  static const allowedPrefixes = [
    'https://upload.wikimedia.org/',
    'https://thumb.wikimedia.org/',
  ];

  /// Thumbnail URL; empty when the worker could not resolve one (the
  /// attribution is still shown).
  final String url;

  /// Title.
  final String title;

  /// Author (plain text).
  final String author;

  /// Licence (plain text).
  final String licence;

  /// Licence link.
  final String? licenceUrl;

  /// Commons page (the attribution link).
  final String pageUrl;

  /// Search term that found it.
  final String? term;

  /// The part the tutor chose to show; null shows the whole picture.
  final ImgCrop? crop;

  /// Whether [url] is on the image host allowlist.
  bool get loadable => allowedPrefixes.any(url.startsWith);

  /// Wire form.
  Json toJson() => compact({
    'url': url.isEmpty ? null : url,
    'title': title,
    'author': author,
    'licence': licence,
    'licence_url': licenceUrl,
    'page_url': pageUrl,
    'term': term,
    'crop': crop?.toJson(),
  });
}

/// The part of a picture to show (`IMG.crop`, DOCS-contract-session §8):
/// edges as fractions of its width and height, from the top-left.
class ImgCrop {
  /// Creates the crop.
  const new(this.left, this.top, this.right, this.bottom);

  /// `[left, top, right, bottom]`, or null when it is not a sound box (the
  /// picture is then shown whole rather than the message failing).
  static ImgCrop? parse(Object? v) {
    if (v is! List || v.length != 4 || v.any((e) => e is! num)) return null;
    final [l, t, r, b] = [for (final e in v) (e as num).toDouble()];
    final sound = 0 <= l && l < r && r <= 1 && 0 <= t && t < b && b <= 1;
    return sound ? ImgCrop(l, t, r, b) : null;
  }

  /// Left edge.
  final double left;

  /// Top edge.
  final double top;

  /// Right edge.
  final double right;

  /// Bottom edge.
  final double bottom;

  /// Share of the width kept.
  double get width => right - left;

  /// Share of the height kept.
  double get height => bottom - top;

  /// Wire form.
  List<double> toJson() => [left, top, right, bottom];
}

/// An inline worker-rendered SVG diagram (<= 8 KB).
class Dgm {
  /// Creates the record.
  const new({required this.title, required this.svg});

  /// Parses a `DGM`.
  factory fromJson(Object? v) {
    final j = asJson(v, 'diagram');
    return Dgm(title: str(j, 'title'), svg: str(j, 'svg'));
  }

  /// Title.
  final String title;

  /// SVG markup.
  final String svg;

  /// Wire form.
  Json toJson() => {'title': title, 'svg': svg};
}

/// A GLSL fragment shader the app draws (`SHD`). The source is the model's
/// text: nothing but the graphics driver's shader compiler ever runs it.
class Shd {
  /// Creates the record.
  const new({required this.title, required this.source});

  /// The longest source taken, as the server's own cap (`tutor/shader.py`).
  static const maxSource = 4000;

  /// Parses a `SHD`; null when it is not a sound one (the message is then
  /// shown without it rather than failing).
  static Shd? parse(Object? v) {
    if (v is! Map) return null;
    final (title, source) = (v['title'], v['source']);
    if (source is! String || source.trim().isEmpty) return null;
    if (source.length > maxSource) return null;
    return Shd(title: title is String ? title : '', source: source);
  }

  /// What it draws, in a few words.
  final String title;

  /// GLSL ES 1.00 source.
  final String source;

  /// Wire form.
  Json toJson() => {'title': title, 'source': source};
}
