{-# LANGUAGE RankNTypes #-}
-- | Layouts are pure functions from a screen rectangle and a list of windows
-- to a rectangle per window. The first window in the list is the master.
module Whiplash.Layout
  ( Rect (..)
  , Layout (..)
  , LayoutInput (..)
  , tall
  , wide
  , full
  , scroll
  , shrinkRect
  , intersectRect
  ) where

data Rect = Rect {rectX, rectY, rectW, rectH :: !Int}
  deriving (Show, Eq)

-- | What a layout may read besides the area and the windows. Only the
-- scrolling layout uses more than the master ratio.
data LayoutInput a = LayoutInput
  { masterRatio :: Double -- ^ 0..1
  , focusedWindow :: Maybe a
  , columnWidth :: a -> Double -- ^ a column's width, a fraction of the area
  , scrollOffset :: Int -- ^ how far the strip was scrolled last time
  }

data Layout = Layout
  { layoutName :: String
  , -- | The scrolling layout: new windows open right after the focused one,
    -- columns have their own widths, and windows may lie outside the area.
    layoutScrolls :: Bool
  , -- | Placements, and the scroll offset to remember for next time.
    arrange :: forall a. Eq a => LayoutInput a -> Rect -> [a] -> ([(a, Rect)], Int)
  }

-- | A layout that only cares about the master ratio.
simple :: String -> (forall a. Double -> Rect -> [a] -> [(a, Rect)]) -> Layout
simple name f = Layout name False (\inp r ws -> (f (masterRatio inp) r ws, 0))

-- | Master on the left, the rest stacked on the right.
tall :: Layout
tall = simple "Tall" go
  where
    go _ _ [] = []
    go _ r [w] = [(w, r)]
    go ratio (Rect x y w h) (m : rest) =
      let mw = round (fromIntegral w * ratio)
       in (m, Rect x y mw h) : column (Rect (x + mw) y (w - mw) h) rest

-- | Master on top, the rest side by side underneath.
wide :: Layout
wide = simple "Wide" go
  where
    go _ _ [] = []
    go _ r [w] = [(w, r)]
    go ratio (Rect x y w h) (m : rest) =
      let mh = round (fromIntegral h * ratio)
       in (m, Rect x y w mh) : row (Rect x (y + mh) w (h - mh)) rest

-- | Every window fills the screen; the focused one is raised on top.
full :: Layout
full = simple "Full" (\_ r ws -> [(w, r) | w <- ws])

-- | The scrolling ("paper") layout of niri, PaperWM and spitfire: every
-- window is a full-height column, as wide as its own fraction of the
-- area, side by side on a strip that may run past the area's edges. The
-- strip scrolls only as much as needed to show the focused column whole
-- (niri's center-focused-column "never") and goes back to the start when
-- everything fits. Columns outside the area get rectangles outside it:
-- whoever places them hides or clips them.
scroll :: Layout
scroll = Layout "Scroll" True go
  where
    go _ _ [] = ([], 0)
    go inp (Rect ax ay aw ah) ws =
      let widthOf v = max 1 (round (clampFrac (columnWidth inp v) * fromIntegral aw))
          widths = map widthOf ws
          starts = scanl (+) 0 widths
          strip = sum widths
          offset
            | strip <= aw = 0
            | otherwise = max 0 (min (strip - aw) (follow (scrollOffset inp)))
          -- Scroll just enough to show the focused column whole.
          follow old = case [(s, w) | (v, s, w) <- zip3 ws starts widths, Just v == focusedWindow inp] of
            ((s, w) : _)
              | s < old -> s
              | s + w > old + aw -> s + w - aw
            _ -> old
       in ( [(v, Rect (ax + s - offset) ay w ah) | (v, s, w) <- zip3 ws starts widths]
          , offset
          )
    clampFrac = max 0.05 . min 1

-- | Split a rectangle into equal horizontal bands, giving the remainder
-- pixels to the last band so nothing is lost to rounding.
column :: Rect -> [a] -> [(a, Rect)]
column (Rect x y w h) ws =
  [ (win, Rect x (y + i * band) w (if i == n - 1 then h - i * band else band))
  | (i, win) <- zip [0 ..] ws
  ]
  where
    n = length ws
    band = h `div` max 1 n

row :: Rect -> [a] -> [(a, Rect)]
row (Rect x y w h) ws =
  [ (win, Rect (x + i * band) y (if i == n - 1 then w - i * band else band) h)
  | (i, win) <- zip [0 ..] ws
  ]
  where
    n = length ws
    band = w `div` max 1 n

shrinkRect :: Int -> Rect -> Rect
shrinkRect g (Rect x y w h) = Rect (x + g) (y + g) (max 1 (w - 2 * g)) (max 1 (h - 2 * g))

-- | The part two rectangles share, if any.
intersectRect :: Rect -> Rect -> Maybe Rect
intersectRect (Rect x1 y1 w1 h1) (Rect x2 y2 w2 h2)
  | x < x' && y < y' = Just (Rect x y (x' - x) (y' - y))
  | otherwise = Nothing
  where
    x = max x1 x2
    y = max y1 y2
    x' = min (x1 + w1) (x2 + w2)
    y' = min (y1 + h1) (y2 + h2)
