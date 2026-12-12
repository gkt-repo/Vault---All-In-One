"""Regenerate multilingual.pdf with Python Cairo, PyGObject, Pango, and Noto.

The checked-in PDF is sufficient for Flutter tests; generation is optional.
"""

from pathlib import Path

import cairo
import gi

gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Pango, PangoCairo


samples = [
    ("Noto Sans", "Latin / Greek / Cyrillic", "Café résumé — Ελληνικά — Привет мир"),
    ("Noto Sans Devanagari", "Hindi", "नमस्ते दुनिया। विद्यार्थी की परीक्षा और पुस्तक।"),
    ("Noto Sans Bengali", "Bengali", "নমস্কার পৃথিবী। শিক্ষার্থীর বই এবং পরীক্ষা।"),
    ("Noto Sans Arabic", "Arabic", "مرحبا بالعالم. كتاب الطالب والاختبار."),
]
surface = cairo.PDFSurface(str(Path(__file__).with_name("multilingual.pdf")), 600, 200)
context = cairo.Context(surface)
for family, label, sample in samples:
    context.set_source_rgb(1, 1, 1)
    context.paint()
    context.set_source_rgb(0, 0, 0)
    for y, font, text in [(20, "Noto Sans 12", label), (65, f"{family} 20", sample)]:
        layout = PangoCairo.create_layout(context)
        layout.set_font_description(Pango.FontDescription(font))
        layout.set_width(550 * Pango.SCALE)
        layout.set_text(text, -1)
        context.move_to(20, y)
        PangoCairo.show_layout(context, layout)
    context.show_page()
surface.finish()
