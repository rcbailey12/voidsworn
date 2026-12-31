"""Corner normals for the C14 hybrid solids: area and angle weighted fans, split at the authored hard edges.

Numpy only. The same rules the clay audit uses, so the painted hull keeps the razor plate lines the clay sheet shows. A fold over
GATE is always hard. A fold between two wide faces is hard from CREASE where the solid's own edge list allows it."""
import numpy as np

GATE, CREASE, WIDE = 32.0, 5.0, 0.030        # degrees, degrees, sheet units


def unit(v):
    n = np.linalg.norm(v, axis=-1, keepdims=True)
    return v / np.where(n < 1e-15, 1.0, n)


def face_normals(V, F):
    d = np.where(F[:, 3] >= 0, F[:, 3], F[:, 0])
    n = 0.5 * (np.cross(V[F[:, 1]] - V[F[:, 0]], V[F[:, 2]] - V[F[:, 0]]) + np.cross(V[F[:, 2]] - V[F[:, 0]], V[d] - V[F[:, 0]]))
    a = np.linalg.norm(n, axis=1)
    return n / np.maximum(a, 1e-20)[:, None], a


def edges(V, F):
    """(pairs, count, face a, face b, dihedral degrees, width a, width b) for every undirected edge"""
    k = np.where(F[:, 3] >= 0, 4, 3)
    a, b, f = [], [], []
    for c in range(4):
        on = c < k
        nx = np.where(c + 1 < k, c + 1, 0)
        a.append(F[on, c]); b.append(F[on, nx[on]]); f.append(np.flatnonzero(on))
    a, b, f = np.concatenate(a), np.concatenate(b), np.concatenate(f)
    lo, hi = np.minimum(a, b), np.maximum(a, b)
    o = np.lexsort((f, hi, lo))
    lo, hi, f = lo[o], hi[o], f[o]
    st = np.flatnonzero(np.concatenate([[True], (np.diff(lo) != 0) | (np.diff(hi) != 0)]))
    cnt = np.diff(np.concatenate([st, [len(lo)]]))
    fn, ar = face_normals(V, F)
    g = np.where(cnt >= 2, f[np.minimum(st + 1, len(f) - 1)], f[st])
    L = np.linalg.norm(V[hi[st]] - V[lo[st]], axis=1)
    d = np.degrees(np.arccos(np.clip((fn[f[st]] * fn[g]).sum(1), -1, 1)))
    return np.stack([lo[st], hi[st]], 1), cnt, f[st], g, d, ar[f[st]] / np.maximum(L, 1e-12), ar[g] / np.maximum(L, 1e-12)


def corner_normals(V, F, E):
    """one unit normal per face corner (faces, 4, 3). V float64, F int64 with -1 in the last column of a triangle"""
    e, cnt, fa, fb, d, wa, wb = edges(V, F)
    s = (d > GATE) | (cnt != 2)
    if len(E):
        n = len(V)
        ok = np.isin(e[:, 0] * n + e[:, 1], E.min(1) * n + E.max(1))
        s |= ok & (d > CREASE) & (wa > WIDE) & (wb > WIDE)
    nf = len(F)
    k = np.where(F[:, 3] >= 0, 4, 3)
    lab = np.arange(nf * 4)
    slot = lambda f, v: f * 4 + np.argmax(F[f] == v[:, None], axis=1)
    j = ~s
    A = np.concatenate([slot(fa[j], e[j, 0]), slot(fa[j], e[j, 1])])
    B = np.concatenate([slot(fb[j], e[j, 0]), slot(fb[j], e[j, 1])])
    while True:
        lo = np.minimum(lab[A], lab[B])
        old = lab.copy()
        np.minimum.at(lab, A, lo); np.minimum.at(lab, B, lo)
        lab = lab[lab]
        if (lab == old).all():
            break
    fn, ar = face_normals(V, F)
    N = np.zeros((nf * 4, 3))
    for c in range(4):
        on = np.flatnonzero(c < k)
        p = V[F[on, c]]
        x, y = unit(V[F[on, (c + 1) % k[on]]] - p), unit(V[F[on, (c - 1) % k[on]]] - p)
        np.add.at(N, lab[on * 4 + c], fn[on] * (np.arccos(np.clip((x * y).sum(1), -1, 1)) * ar[on])[:, None])
    return unit(N[lab]).reshape(nf, 4, 3)
