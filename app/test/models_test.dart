import 'package:flutter_test/flutter_test.dart';
import 'package:stickerfree/models.dart';

void main() {
  test('CropData stays in bounds even when crop exceeds photo', () {
    const oversized = CropData(x: 0, y: 0, w: 1000.5, h: 800.5);
    final moved = oversized.drag(
      const CropHandle.move(),
      10,
      10,
      null,
      1000,
      800,
    );
    expect(moved.x, 0);
    expect(moved.y, 0);
    expect(moved.w, 1000);
    expect(moved.h, 800);
  });

  test('CropData withRatio preserves ratio within bounds', () {
    final c = CropData.full(1000, 500).withRatio(1.0, 1000, 500);
    expect(c.x, closeTo(250, 0.01));
    expect(c.y, closeTo(0, 0.01));
    expect(c.w, closeTo(500, 0.01));
    expect(c.h, closeTo(500, 0.01));
  });

  test('PackData pendingMessage validates name, author and min stickers', () {
    const empty = PackData(id: '1');
    expect(empty.pendingMessage, 'Escribe un nombre para tu paquete');

    const noAuthor = PackData(id: '1', name: 'Gatos');
    expect(noAuthor.pendingMessage, 'Escribe el autor del paquete');

    const tooFew = PackData(
      id: '1',
      name: 'Gatos',
      author: 'Yo',
      stickers: [StickerData(id: 's1')],
    );
    expect(
      tooFew.pendingMessage,
      'Agrega 2 stickers más para añadir este paquete a WhatsApp',
    );

    const valid = PackData(
      id: '1',
      name: 'Gatos',
      author: 'Yo',
      stickers: [
        StickerData(id: 's1'),
        StickerData(id: 's2'),
        StickerData(id: 's3'),
      ],
    );
    expect(valid.pendingMessage, isNull);
  });
}
