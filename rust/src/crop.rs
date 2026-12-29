//! Recorte rectangular, como el editor de la galería: libre o con proporción fija.
use serde::{Deserialize, Serialize};

/// Rectángulo en píxeles de la foto guardada. `w == 0` significa «foto completa».
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Default)]
pub struct Crop {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

/// Lado mínimo del recorte, en píxeles de la foto.
const MIN: f32 = 32.0;

/// Proporciones ancho/alto de los botones: Libre, 1:1, 4:3, 3:4, 3:2, 16:9, 9:16.
pub const RATIOS: [Option<f32>; 7] = [
    None,
    Some(1.0),
    Some(4.0 / 3.0),
    Some(3.0 / 4.0),
    Some(3.0 / 2.0),
    Some(16.0 / 9.0),
    Some(9.0 / 16.0),
];

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Handle {
    Move,
    /// Esquina: (derecha, abajo).
    Corner(bool, bool),
}

impl Crop {
    pub fn full(w: f32, h: f32) -> Crop {
        Crop {
            x: 0.0,
            y: 0.0,
            w,
            h,
        }
    }

    /// El recorte guardado, o la foto completa si no hay ninguno.
    pub fn or_full(self, w: f32, h: f32) -> Crop {
        if self.w > 0.0 && self.h > 0.0 {
            self
        } else {
            Crop::full(w, h)
        }
    }

    /// Mayor rectángulo con la proporción `r` dentro de la foto, centrado donde estaba el recorte.
    pub fn with_ratio(self, r: Option<f32>, w: f32, h: f32) -> Crop {
        let Some(r) = r else { return self };
        if w <= 0.0 || h <= 0.0 || r <= 0.0 {
            return Crop::full(w.max(0.0), h.max(0.0));
        }
        let (cw, ch) = if w / h > r { (h * r, h) } else { (w, w / r) };
        let cw = cw.min(w);
        let ch = ch.min(h);
        let half_w = cw / 2.0;
        let half_h = ch / 2.0;
        let cx = (self.x + self.w / 2.0).clamp(half_w, (w - half_w).max(half_w));
        let cy = (self.y + self.h / 2.0).clamp(half_h, (h - half_h).max(half_h));
        Crop {
            x: (cx - half_w).clamp(0.0, (w - cw).max(0.0)),
            y: (cy - half_h).clamp(0.0, (h - ch).max(0.0)),
            w: cw,
            h: ch,
        }
    }

    /// Qué se toca en el punto `p`: una esquina (con margen `tol`), el interior o nada.
    pub fn hit(self, p: (f32, f32), tol: f32) -> Option<Handle> {
        for right in [false, true] {
            for bottom in [false, true] {
                let cx = if right { self.x + self.w } else { self.x };
                let cy = if bottom { self.y + self.h } else { self.y };
                if (p.0 - cx).abs() <= tol && (p.1 - cy).abs() <= tol {
                    return Some(Handle::Corner(right, bottom));
                }
            }
        }
        let inside =
            p.0 >= self.x && p.0 <= self.x + self.w && p.1 >= self.y && p.1 <= self.y + self.h;
        inside.then_some(Handle::Move)
    }

    /// Resultado de arrastrar `handle` una distancia `d` desde este recorte, dentro de una foto `w` × `h`.
    pub fn drag(self, handle: Handle, d: (f32, f32), r: Option<f32>, w: f32, h: f32) -> Crop {
        if w <= 0.0 || h <= 0.0 {
            return Crop::default();
        }
        match handle {
            Handle::Move => {
                let cw = self.w.min(w);
                let ch = self.h.min(h);
                Crop {
                    x: (self.x + d.0).clamp(0.0, (w - cw).max(0.0)),
                    y: (self.y + d.1).clamp(0.0, (h - ch).max(0.0)),
                    w: cw,
                    h: ch,
                }
            }
            Handle::Corner(right, bottom) => {
                // La esquina opuesta queda fija dentro de la foto.
                let ax = (if right { self.x } else { self.x + self.w }).clamp(0.0, w);
                let ay = (if bottom { self.y } else { self.y + self.h }).clamp(0.0, h);
                let px = (if right { self.x + self.w } else { self.x }) + d.0;
                let py = (if bottom { self.y + self.h } else { self.y }) + d.1;
                let max_w = (if right { w - ax } else { ax }).max(1.0);
                let max_h = (if bottom { h - ay } else { ay }).max(1.0);
                let mut nw = (if right { px - ax } else { ax - px }).clamp(MIN.min(max_w), max_w);
                let mut nh = (if bottom { py - ay } else { ay - py }).clamp(MIN.min(max_h), max_h);
                if let Some(r) = r {
                    if nw / nh > r {
                        nw = (nh * r).min(max_w);
                    } else {
                        nh = (nw / r).min(max_h);
                    }
                }
                Crop {
                    x: if right { ax } else { (ax - nw).max(0.0) },
                    y: if bottom { ay } else { (ay - nh).max(0.0) },
                    w: nw,
                    h: nh,
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn close(a: f32, b: f32) -> bool {
        (a - b).abs() < 0.01
    }

    #[test]
    fn ratio_fits_inside_photo() {
        let c = Crop::full(1000.0, 500.0).with_ratio(Some(1.0), 1000.0, 500.0);
        assert_eq!(
            c,
            Crop {
                x: 250.0,
                y: 0.0,
                w: 500.0,
                h: 500.0
            }
        );
        let c = Crop::full(1000.0, 500.0).with_ratio(Some(9.0 / 16.0), 1000.0, 500.0);
        assert!(close(c.w / c.h, 9.0 / 16.0) && close(c.h, 500.0));
        assert_eq!(
            Crop::full(10.0, 10.0).with_ratio(None, 10.0, 10.0),
            Crop::full(10.0, 10.0)
        );
    }

    #[test]
    fn move_stays_inside_even_if_crop_exceeds_photo() {
        let c = Crop {
            x: 100.0,
            y: 100.0,
            w: 200.0,
            h: 200.0,
        };
        assert_eq!(
            c.drag(Handle::Move, (-500.0, 900.0), None, 1000.0, 800.0),
            Crop {
                x: 0.0,
                y: 600.0,
                ..c
            }
        );
        // No debe hacer panic si el recorte supera por redondeo el ancho/alto de la foto.
        let oversized = Crop {
            x: 0.0,
            y: 0.0,
            w: 1000.5,
            h: 800.5,
        };
        let moved = oversized.drag(Handle::Move, (10.0, 10.0), None, 1000.0, 800.0);
        assert_eq!(
            moved,
            Crop {
                x: 0.0,
                y: 0.0,
                w: 1000.0,
                h: 800.0
            }
        );
    }

    #[test]
    fn corner_keeps_ratio_and_bounds() {
        let c = Crop {
            x: 100.0,
            y: 100.0,
            w: 400.0,
            h: 300.0,
        };
        let r = Some(4.0 / 3.0);
        let n = c.drag(
            Handle::Corner(true, true),
            (5000.0, 5000.0),
            r,
            1000.0,
            800.0,
        );
        assert!(close(n.w / n.h, 4.0 / 3.0), "{n:?}");
        assert!(
            n.x == 100.0 && n.y == 100.0 && n.x + n.w <= 1000.01 && n.y + n.h <= 800.01,
            "{n:?}"
        );
        let n = c.drag(
            Handle::Corner(false, false),
            (-50.0, 20.0),
            None,
            1000.0,
            800.0,
        );
        assert_eq!(
            n,
            Crop {
                x: 50.0,
                y: 120.0,
                w: 450.0,
                h: 280.0
            }
        );
        let n = c.drag(
            Handle::Corner(true, true),
            (-1000.0, -1000.0),
            None,
            1000.0,
            800.0,
        );
        assert!(n.w >= MIN && n.h >= MIN);
    }

    #[test]
    fn hit_corners_then_inside() {
        let c = Crop {
            x: 100.0,
            y: 100.0,
            w: 200.0,
            h: 200.0,
        };
        assert_eq!(
            c.hit((295.0, 305.0), 20.0),
            Some(Handle::Corner(true, true))
        );
        assert_eq!(c.hit((200.0, 200.0), 20.0), Some(Handle::Move));
        assert_eq!(c.hit((10.0, 10.0), 20.0), None);
    }
}
