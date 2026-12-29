# LAWS-2: the one organism, as built

One graph. Its nodes are organs; its links are mother-child and contact. Every organ is a tip and may bear a crown of its own. Nothing else exists. Constants in brackets are choices, not results.

## 1. Form: Sim(3) and the conformal group
1. A crown is a surface of revolution, unrolled to the strip (s, f): ds = conformal length along it, f = angle. d ln r/ds = l(s), dz/ds = -r sqrt(1 - l^2). Unrolling keeps angles.
2. The k-th organ from the tip sits at s = -h (sum of the rooms w of its younger sisters + w_k/2) [h = 0.14]. An organ never moves by itself: each birth pushes its elder sisters outward, all by the same rule.
3. Its territory is its cell in the power diagram of the sisters (weight 2 h w), cut by the rim (s = 0) and by its own disc [radius 1.35 sqrt(2 h w)].
4. The child's strip is fitted into its cell by a similarity, and the child's crown is lifted through the mother's, and so on to the root: position = product of the maps from the root down. The same rule at every level.
5. Profile l(s) = 0.90 tanh(0.65 - s), begun flat and filled as life fills the crown: steepness 0.35 + 0.65 (1 - exp(-(q-1)/12)), q = what lives in the crown. The root alone has a closing profile, so that the body is a closed bulb.
6. Room: w = g min(1.6, q e^(-2 l S)), g = smoothstep of presence x, S = the skin between it and the tip [l = 0.75]. Every tip wants the same skin, reckoned from the bare tip outward.

## 2. Place
7. A newborn takes the angle where the sum over its elder sisters of (2/(1 + c))^2 is least; c = (d^2 - r1^2 - r2^2)/(2 r1 r2) is the contact number, invariant under all conformal maps. Chance of 0.01 radian is added.
8. Where a crown has fewer than 30 organs, the missing elders are silent marks, taken from one of 40 tips that were each grown alone by rule 7, slowly (first interval 1 e-fold, shrinking to h). Hand and turn are by chance. **Without the marks crowns do not find the golden angle; see numbers.txt.**
9. It is linked to its mother and to at most 3 elder sisters whose cells share a side with its own.

## 3. Life: U(1), and an amount that cannot change
10. Each organ holds a living amplitude a and a sleeping one d (complex). Amount = sum of |a|^2 + |d|^2 = N [1.1 million].
11. Each link carries a phase U = the overlap phase of the spin-1/2 states of the two normals. Round a loop it is half the solid angle the normals enclose. Changing the phase at an organ by u and its links by u changes nothing.
12. From an action, H = sum over links w (a_i* U a_j + c.c.) + sum over organs 3 (n - 4 ln(1 + n/4)), n = |a|^2 [w = 0.1]. Symmetric under a common phase; by Noether the amount is conserved and the link current is its current.
13. Directed moves, from no action: a pair's amounts go toward given shares at a given rate. Each is a rotation of the pair in the plane (|x|, |y|), so the amount is conserved by construction, not by Noether.
   - waking and sleeping, a <-> d in one organ, toward v : 1 at rate 1, v = 0.2 + exp(-(c/6)^2), c = the organ's clock;
   - feeding, d <-> d along links, toward the hungers C at rate 0.15 (4 where one end closes or is shaded); C = exp(-(c/6)^2) + 0.12.
14. The clock runs 1 + 3 n/(1 + n) (+4 in the shade): to live much is to age fast.
15. One step (dt = 0.1): half of 12's inner turn and 13's waking; feeding and hops, link colours forward then backward; the other half; events.

## 4. Birth, shade, succession, death
16. An organ bears when n >= 1 and 0.6 has passed since its last child, and, for the first child, when 6 younger sisters exist (the root always may). The child gets 0.382 of the mother's living amount by one rotation, in the mother's phase carried along the link.
17. Shade: 54 younger sisters, or a shaded mother. A shaded organ bears no more, hungers 0.004 and wakes 0.2. The root is never shaded.
18. Succession: a crown whose clock is past 28 closes its youngest childless child over 1.2; the child then takes the mother's place and all her links, and both amounts by complete rotations.
19. Death: a childless organ closes over 1.2 when its clock is past 28, or when it holds less than 0.02. All it has goes to its neighbours by complete rotations, in shares of hunger.
20. Why it cannot end: rotations keep N; the way back 0.2 > 0 is always open; if nothing were born, all would die down to the root, which would hold N and wake N 0.2/1.2 of it. So births never stop if N > qb (1 + v)/v = 6.

## 5. Descent
21. The eye's path is a cumulative B-spline in Sim(3): g0 exp(B1 log(g0^-1 g1)) exp(B2 log(g1^-1 g2)) exp(B3 log(g2^-1 g3)) through the frames of nested crowns, kept outside every crown it passes.
22. Crowns two levels above the eye wither (their hunger falls to 0.004, all but the path is shaded). When the root has one child left, it dies into that child by a complete rotation, and the child is the root. This is a rule about the observer, used only in the descent.

## 6. Picture
23. A line is a relation in the state. Walls (cell sides shared by two organs) are lit by |a_i + U a_j|^2: neighbours in step are bright. Ties (contacts, mother-child) are drawn from apex to shared side; light on them moves by the amount that has truly crossed, one pulse for each third of what the pair holds.
24. Ember, amber, ivory by the living light; blue where sleep outweighs life. Depth: near skins hide what is behind; lines dim and soften with distance from the focus. No glow, no bloom, no light that is not in the state.
