# Convergence of the solvers

The 2D Poisson problem on a 256 x 256 grid, tolerance 1e-6.

| Solver       | Steps | Residual |
| :----------- | ----: | -------: |
| Jacobi       |  4120 |   9.8e-7 |
| Gauss-Seidel |  2063 |   9.9e-7 |
| SOR (1.9)    |    61 |   8.1e-7 |

SOR converges in **61** steps.
