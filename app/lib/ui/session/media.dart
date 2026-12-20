/// Pictures and diagrams in a tutor message (DOCS-contract §8): Commons
/// thumbnails loaded only from upload.wikimedia.org, always with
/// "author · licence" linked to the Commons page (attribution stays even
/// when the picture fails to load); worker-drawn SVG rendered inline.
library;

import 'package:design_system/design_system.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tutor/model/message.dart';
import 'package:tutor/ui/common.dart';
import 'package:tutor/widgets/content_text.dart';
import 'package:tutor/widgets/spoken_label.dart';

/// One Commons picture with its attribution.
class CommonsFigure extends StatelessWidget {
  /// Creates the figure; [maxHeight] caps the picture (dp).
  const new(this.img, {this.maxHeight = 360, super.key});

  /// The picture.
  final Img img;

  /// The tallest the picture gets (dp).
  final double maxHeight;

  /// The light surface behind the picture (tests find it by this).
  static const Key backingKey = ValueKey('commons-figure-backing');

  /// The mark that says the picture is cropped (tests find it by this).
  static const Key croppedKey = ValueKey('commons-figure-cropped');

  @override
  Widget build(BuildContext context) {
    final caption = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (img.loadable)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                // Commons line drawings are mostly dark ink on a transparent
                // background, drawn for a white page: on the dark theme they
                // vanish. A light backing (as the diagrams have) keeps them
                // readable; an opaque photo covers it and looks unchanged.
                child: ColoredBox(
                  key: CommonsFigure.backingKey,
                  color: AppPalette.paperRaised,
                  child: Image.network(
                    img.url,
                    semanticLabel: img.title,
                    fit: BoxFit.contain,
                    // A crop applies to the loaded picture only; the error
                    // glyph (errorBuilder) is never cut.
                    frameBuilder: (context, child, frame, sync) =>
                        switch (img.crop) {
                          final crop? => CroppedPicture(crop, child),
                          null => child,
                        },
                    errorBuilder: (context, error, stack) => SpokenLabel(
                      semanticLabel: 'Picture did not load: ${img.title}',
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Attribution is the picture's own metadata: content.
              ContentText('${img.title} - ${img.author} ·', style: caption),
              // CC BY-SA asks that a change be indicated: a crop mark.
              if (img.crop != null)
                const SpokenLabel(
                  key: CommonsFigure.croppedKey,
                  semanticLabel: 'cropped from the original',
                  child: Icon(Icons.crop, size: AppTextSize.label),
                ),
              ContentScope(
                child: LinkText(img.licence, img.licenceUrl ?? img.pageUrl),
              ),
              Text('·', style: caption),
              GlyphButton(
                icon: Icons.open_in_new,
                semanticLabel: 'Wikimedia Commons',
                tooltip: (l) => l.tooltip_open,
                onPressed: () => openLink(img.pageUrl),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Only [crop]'s part of a loaded picture, never shown larger than the
/// picture's own pixels (as an uncropped one) and scaled down to fit.
class CroppedPicture extends StatelessWidget {
  /// Shows [crop]'s part of [child].
  const new(this.crop, this.child, {super.key});

  /// The part to show.
  final ImgCrop crop;

  /// The loaded picture.
  final Widget child;

  /// Align's offset for an edge: puts [start] of the child at the box's
  /// start when [keep] of it shows.
  static double _at(double start, double keep) =>
      keep >= 1 ? 0 : 2 * start / (1 - keep) - 1;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.topLeft,
    child: ClipRect(
      child: Align(
        alignment: Alignment(
          _at(crop.left, crop.width),
          _at(crop.top, crop.height),
        ),
        widthFactor: crop.width,
        heightFactor: crop.height,
        child: child,
      ),
    ),
  );
}

/// A worker-drawn diagram.
class DiagramView extends StatelessWidget {
  /// Creates the view; [maxHeight] caps the drawing (dp).
  const new(this.diagram, {this.maxHeight = 320, super.key});

  /// The diagram.
  final Dgm diagram;

  /// The tallest the drawing gets (dp).
  final double maxHeight;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          color: AppPalette.paperRaised,
          padding: const EdgeInsets.all(AppSpacing.sm),
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SvgPicture.string(
            diagram.svg,
            semanticsLabel: diagram.title,
            errorBuilder: (context, error, stack) => SpokenLabel(
              semanticLabel: 'Diagram could not be drawn.',
              child: Icon(
                Icons.broken_image_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ),
        Row(
          children: [
            const SpokenLabel(
              semanticLabel: 'drawn by code (schemdraw)',
              child: Icon(Icons.draw_outlined, size: AppTextSize.label),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: ContentText(
                diagram.title,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
