"""Self-test for review.py empty_sky() on main's grainy deep sky (issue 3031).

Plain Python with Pillow, no Blender, no GPU:
  python -B contrib/opus/pc/2569/test_review_sky.py

fixtures_3031/ holds the V16_37 camera 170 before/after crops cut from the LOOK3020R1 pilot sheet
(relay pc-out-3020r1 d0a40287, before main d0d82bd9, after bdcc6d40). The old flat-corner rule raised
"not enough flat sky pixels" on them; the grainy-sky test below fails on the old check.
"""

import random
import sys
import unittest
from pathlib import Path

from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import review  # noqa: E402

FIX = HERE / 'fixtures_3031'


def grainy_sky(size=(320, 180), base=10, lift=0, seed=7):
    """A dark sky with fixed per-pixel grain, a few stars and a hull block in the middle."""
    rng = random.Random(seed)
    w, h = size
    im = Image.new('RGB', size)
    im.putdata([tuple(max(0, min(255, base + lift + rng.randint(-5, 5) + d)) for d in (0, -2, 3))
                for _ in range(w * h)])
    d = ImageDraw.Draw(im)
    for x, y in ((20, 12), (300, 15), (40, 25), (270, 9)):
        d.point((x, y), fill=(220, 220, 230))
    d.rectangle((90, 60, 230, 130), fill=(90, 85, 80))
    return im


class EmptySky(unittest.TestCase):
    def test_kept_look3020_crops_measure(self):
        before, after = (Image.open(FIX / f'V16_37_c170_{s}.png').convert('RGB') for s in ('before', 'after'))
        p95, peak, count = review.empty_sky(before, after)
        self.assertGreaterEqual(count, 24)
        self.assertLessEqual(peak, 2, 'the same deep sky on both sides must pass')

    def test_grainy_sky_has_samples_and_passes(self):
        # Fails on the old check: the grain keeps every raw local range above 3.
        p95, peak, count = review.empty_sky(grainy_sky(), grainy_sky())
        self.assertGreaterEqual(count, 24)
        self.assertEqual(peak, 0)

    def test_lifted_sky_is_caught(self):
        p95, peak, _ = review.empty_sky(grainy_sky(), grainy_sky(lift=4))
        self.assertGreater(peak, 2)
        self.assertGreater(p95, 2)
        before = Image.open(FIX / 'V16_37_c170_before.png').convert('RGB')
        lifted = before.point(lambda v: min(255, v + 3))
        self.assertGreater(review.empty_sky(before, lifted)[1], 2)

    def test_stars_are_not_samples(self):
        # A star that only appears after must not count: its 3x3 mean still has local contrast.
        before = grainy_sky()
        after = before.copy()
        ImageDraw.Draw(after).point((60, 14), fill=(255, 255, 255))
        self.assertLessEqual(review.empty_sky(before, after)[1], 2)

    def test_busy_corners_still_refuse(self):
        # Pure noise with no smooth sky must still refuse rather than report a number.
        rng = random.Random(3)
        noise = Image.new('RGB', (320, 180))
        noise.putdata([(rng.randint(0, 255),) * 3 for _ in range(320 * 180)])
        with self.assertRaises(ValueError):
            review.empty_sky(noise, noise)


if __name__ == '__main__':
    unittest.main()
