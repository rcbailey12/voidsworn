"""Corner normals for the frozen D22 hybrid meshes: plain numpy, so the Blender build and the processor checks give the same numbers."""
import numpy as np

GATE, CREASE, WIDE = 32.0, 5.0, 0.03


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-20)


def face_normals(V, F):
    d = np.where(F[:, 3] >= 0, F[:, 3], F[:, 0])
    n = .5 * (np.cross(V[F[:, 1]] - V[F[:, 0]], V[F[:, 2]] - V[F[:, 0]]) + np.cross(V[F[:, 2]] - V[F[:, 0]], V[d] - V[F[:, 0]]))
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
    lo, hi, f, fw = lo[o], hi[o], f[o], (a < b)[o]
    new = np.concatenate([[True], (np.diff(lo) != 0) | (np.diff(hi) != 0)])
    st = np.flatnonzero(new)
    cnt = np.diff(np.concatenate([st, [len(lo)]]))
    fn, ar = face_normals(V, F)
    g = np.where(cnt >= 2, f[np.minimum(st + 1, len(f) - 1)], f[st])
    turn = np.where(cnt == 2, fw[st] != fw[np.minimum(st + 1, len(f) - 1)], True)
    L = np.linalg.norm(V[hi[st]] - V[lo[st]], axis=1)
    d = np.degrees(np.arccos(np.clip((fn[f[st]] * fn[g]).sum(1), -1, 1)))
    return np.stack([lo[st], hi[st]], 1), cnt, f[st], g, d, ar[f[st]] / np.maximum(L, 1e-12), ar[g] / np.maximum(L, 1e-12), turn


def corner_normals(V, F, E):
    """one unit normal for every face corner, (faces, 4, 3): area and angle weighted, split at the hard edges"""
    ed = edges(V, F)
    e, cnt, fa, fb, turn, wa, wb = ed[:7]
    hard = (turn > GATE) | (cnt != 2)
    if len(E):
        n = len(V); ok = np.isin(e[:, 0] * n + e[:, 1], np.minimum(E[:, 0], E[:, 1]) * n + np.maximum(E[:, 0], E[:, 1]))
        hard |= ok & (turn > CREASE) & (wa > WIDE) & (wb > WIDE)
    k = np.where(F[:, 3] >= 0, 4, 3); lab = np.arange(len(F) * 4)
    slot = lambda f, v: f * 4 + np.argmax(F[f] == v[:, None], axis=1)
    j = ~hard & (cnt == 2)
    A = np.concatenate([slot(fa[j], e[j, 0]), slot(fa[j], e[j, 1])]); B = np.concatenate([slot(fb[j], e[j, 0]), slot(fb[j], e[j, 1])])
    while True:
        lo, old = np.minimum(lab[A], lab[B]), lab.copy()
        np.minimum.at(lab, A, lo); np.minimum.at(lab, B, lo); lab = lab[lab]
        if (lab == old).all():
            break
    fn, area = face_normals(V, F); N = np.zeros((len(F) * 4, 3))
    for c in range(4):
        on = np.flatnonzero(c < k); p = V[F[on, c]]
        x, y = unit(V[F[on, (c + 1) % k[on]]] - p), unit(V[F[on, (c - 1) % k[on]]] - p)
        np.add.at(N, lab[on * 4 + c], fn[on] * (np.arccos(np.clip((x * y).sum(1), -1, 1)) * area[on])[:, None])
    return unit(N[lab]).reshape(len(F), 4, 3)
