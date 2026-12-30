"""Opus machined normals and projected UVs, with per-piece crease thresholds."""
import numpy as np

def shape(V, T):
    a, b, c = (V[T[:, i]] for i in range(3))
    n = np.cross(b - a, c - a)
    A2 = np.linalg.norm(n, axis=1)
    L = np.stack([np.linalg.norm(b - a, axis=1), np.linalg.norm(c - b, axis=1), np.linalg.norm(a - c, axis=1)], 1)
    return n, A2, L.max(1) ** 2 / np.maximum(A2, 1e-30), A2 / np.maximum(L.max(1), 1e-30)

def edges(T):
    """(undirected keys, face, side) for every triangle edge"""
    E = np.concatenate([T[:, [0, 1]], T[:, [1, 2]], T[:, [2, 0]]])
    f = np.tile(np.arange(len(T)), 3)
    return E, f

def corner_normals(V, T, gate):
    """angle gated smooth normals, each smooth fan weighted by face area (Blender WEIGHTED_NORMAL, face area, weight 50, keep
    sharp). Returns (n per corner, fan id per corner, sharp edges)."""
    n, A2, _, _ = shape(V, T)
    fn = n / np.maximum(A2, 1e-30)[:, None]
    nt, nv = len(T), len(V)
    E, f = edges(T)
    lo, hi = E.min(1), E.max(1)
    key = lo * nv + hi
    o = np.argsort(key, kind='stable')
    same = key[o][1:] == key[o][:-1]
    i, j = o[:-1][same], o[1:][same]
    c = np.einsum('ij,ij->i', fn[f[i]], fn[f[j]])
    ok = c > np.cos(np.radians(gate[f[i]]))
    side = lambda q, v: f[q] + nt * np.where(T[f[q], 0] == v, 0, np.where(T[f[q], 1] == v, 1, 2))
    a = np.concatenate([side(i[ok], lo[i[ok]]), side(i[ok], hi[i[ok]])])
    b = np.concatenate([side(j[ok], lo[j[ok]]), side(j[ok], hi[j[ok]])])
    p = np.arange(3 * nt)
    while True:
        m = np.minimum(p[a], p[b])
        q = p.copy()
        np.minimum.at(q, a, m)
        np.minimum.at(q, b, m)
        q = q[q]
        if (q == p).all():
            break
        p = q
    S = np.zeros((3 * nt, 3))
    np.add.at(S, p, np.tile(n, (3, 1)))
    L = np.linalg.norm(S, axis=1)
    N = (S / np.maximum(L, 1e-30)[:, None])[p]
    return N.reshape(3, nt, 3).transpose(1, 0, 2), p.reshape(3, nt).T, int((~ok).sum())

def box_uv(V, T, fan=None):
    """one flat chart direction per smooth fan of faces: the axis each face looks along"""
    n, A2, _, _ = shape(V, T)
    ax = np.abs(n).argmax(1)
    sg = np.sign(n[np.arange(len(T)), ax])
    u = np.array([1, 0, 0])[ax]
    v = np.array([2, 2, 1])[ax]
    P = V[T]
    r = np.arange(len(T))[:, None]
    c = np.arange(3)[None, :]
    return np.stack([P[r, c, u[:, None]] * np.where((ax == 0) == (sg > 0), 1, -1)[:, None] * np.where(ax == 2, -1, 1)[:, None], P[r, c, v[:, None]]], -1), ax * 2 + (sg > 0)
