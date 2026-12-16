import 'package:syncfusion_flutter_xlsio/xlsio.dart' as x;

void styleReportCells(x.Range cells) {
  cells.cellStyle
    ..fontName = 'Calibri'
    ..fontSize = 11
    ..fontColor = '#24324B'
    ..vAlign = x.VAlignType.center
    ..wrapText = true;
  cells.cellStyle.borders.all
    ..lineStyle = x.LineStyle.thin
    ..color = '#DCE3EC';
}

void styleReportHeader(x.Range cells, {String color = '#302044'}) {
  styleReportCells(cells);
  cells.cellStyle
    ..backColor = color
    ..fontColor = '#FFFFFF'
    ..bold = true;
}

void styleReportStatus(x.Range cell, String status) {
  final (background, foreground) = switch (status) {
    'Completed' => ('#E5F4EB', '#17603D'),
    'Ongoing' => ('#E7F0FF', '#1759A5'),
    'Review required' || 'Not found' => ('#FCE9E7', '#A32922'),
    'Partially prepared' => ('#FFF0D7', '#935700'),
    'Barcode unreadable' => ('#F0E8FA', '#6B3E9A'),
    'Not recorded' => ('#FFF0D7', '#935700'),
    _ => ('#EEF1F5', '#596777'),
  };
  cell.cellStyle
    ..backColor = background
    ..fontColor = foreground
    ..bold = true;
}
