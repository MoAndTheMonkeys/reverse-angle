use std::slice;
const D: usize = 6;
const P: usize = D + 1;
const MODEL: usize = 2 * D + 2 * P;

#[no_mangle]
pub unsafe extern "C" fn ra_fit(rows: *const f64, n: i32, out: *mut f64) -> i32 {
    if !(8..=64).contains(&n) {
        return 0;
    }
    let rows = slice::from_raw_parts(rows, n as usize * (D + 2));
    if !rows.iter().all(|v| v.is_finite()) {
        return 0;
    }
    let m = slice::from_raw_parts_mut(out, MODEL);
    m.fill(0.);
    let mut a = [[0.; P + 2]; P];
    for j in 0..D {
        let values = rows.chunks_exact(D + 2).map(|r| r[j]);
        m[j] = values.clone().sum::<f64>() / n as f64;
        let sd = (values.map(|v| (v - m[j]).powi(2)).sum::<f64>() / n as f64).sqrt();
        m[D + j] = sd.max([0.015, 0.015, 0.10, 0.10, 0.06, 0.06][j]);
    }
    for r in rows.chunks_exact(D + 2) {
        let mut q = [1.; P];
        for j in 0..D {
            q[j + 1] = (r[j] - m[j]) / m[D + j];
        }
        for i in 0..P {
            for j in 0..P {
                a[i][j] += q[i] * q[j];
            }
            for j in 0..2 {
                a[i][P + j] += q[i] * r[D + j];
            }
        }
    }
    for j in 1..P {
        a[j][j] += if j <= 2 { 0.18 } else { 1.5 };
    }
    for i in 0..P {
        let scale = a[i][i];
        if scale.abs() < 1e-10 {
            return 0;
        }
        for v in &mut a[i] {
            *v /= scale;
        }
        for j in 0..P {
            if i == j {
                continue;
            }
            let f = a[j][i];
            for k in i..P + 2 {
                a[j][k] -= a[i][k] * f;
            }
        }
    }
    for j in 0..2 {
        for i in 0..P {
            m[D * 2 + j * P + i] = a[i][P + j];
        }
    }
    1
}

#[no_mangle]
pub unsafe extern "C" fn ra_gaze(model: *const f64, features: *const f64, xy: *mut f64) {
    let m = slice::from_raw_parts(model, MODEL);
    let x = slice::from_raw_parts(features, D);
    let y = slice::from_raw_parts_mut(xy, 2);
    for j in 0..2 {
        let b = 2 * D + j * P;
        y[j] = m[b];
        for k in 0..D {
            y[j] += m[b + 1 + k] * (x[k] - m[k]) / m[D + k];
        }
    }
}

#[no_mangle]
pub extern "C" fn ra_sample_duration(start: f64, next: f64) -> f64 {
    (next - start).clamp(0., 0.2)
}

#[no_mangle]
pub unsafe extern "C" fn ra_stats(samples: *const f64, n: i32, duration: f64, out: *mut f64) {
    let y = slice::from_raw_parts_mut(out, 3);
    y.fill(0.);
    if n > 0 {
        let s = slice::from_raw_parts(samples, n as usize * 3);
        for i in (0..s.len()).step_by(3) {
            let dt = ra_sample_duration(s[i], s.get(i + 3).copied().unwrap_or(duration).min(duration));
            if s[i + 1].is_finite() && s[i + 2].is_finite() {
                let inside = (0.0..=1.0).contains(&s[i + 1]) && (0.0..=1.0).contains(&s[i + 2]);
                y[if inside { 0 } else { 1 }] += dt;
            }
        }
    }
    y[2] = (duration - y[0] - y[1]).max(0.);
}

#[test]
fn holdout() {
    let mut data = vec![];
    for y in [0.1, 0.5, 0.9] {
        for x in [0.1, 0.5, 0.9] {
            data.extend([x * 0.3, y * 0.25, 0., 0., 0., 0., x, y]);
        }
    }
    let mut m = [0.; MODEL];
    let mut p = [0.; 2];
    unsafe {
        assert_eq!(ra_fit(data.as_ptr(), 7, m.as_mut_ptr()), 0);
        assert_eq!(ra_fit(data.as_ptr(), 9, m.as_mut_ptr()), 1);
        ra_gaze(
            m.as_ptr(),
            [0.06, 0.2, 0., 0., 0., 0.].as_ptr(),
            p.as_mut_ptr(),
        );
    }
    assert!((p[0] - 0.2).abs() < 0.02 && (p[1] - 0.8).abs() < 0.02);
}
#[test]
fn missing_stays_unknown() {
    let mut s = [0.; 3];
    unsafe {
        ra_stats(
            [0., 0.2, 0.5, 0.1, 1.3, 0.5, 0.6, f64::NAN, 0.5].as_ptr(),
            3,
            1.,
            s.as_mut_ptr(),
        );
    }
    for (x, y) in s.iter().zip([0.1, 0.2, 0.7]) {
        assert!((x - y).abs() < 1e-6);
    }
}
