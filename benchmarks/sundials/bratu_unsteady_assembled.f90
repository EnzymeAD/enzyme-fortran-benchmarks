! REQUIRES: fortran
! RUN: %if flangenzyme %{ %fc -O2 %loadFortran %loadFlangEnzyme %s -o %t2 && %t2 9 | FileCheck %s %}

! Timing benchmark for assembling the Jacobian of the time-dependent 1D
! Bratu problem
!
!   u_t = u_xx + lambda * exp(u) on (0, 1),  u(0, t) = u(1, t) = 0,  u(x, 0) = 0,
!
! discretized in space with central differences (method of lines). The
! residual routine's tridiagonal Jacobian is assembled either with Enzyme
! forward mode (adjoint) or from a reference hand-derived formula, both
! with the same three-colour scheme. This mirrors what a stiff ODE solver
! such as DVODE with MF = 21 asks of a user jac routine: Enzyme
! differentiates the model, not the integrator. Only the Jacobian
! assembly is timed; the ODE solve itself is not run. The Enzyme Jacobian
! is checked against the reference, and the primal run times the residual
! evaluation itself.

module bratu_implicit_euler
  use, intrinsic :: iso_fortran_env, only: real64
  implicit none
  private
  public :: dp, residual, jacobian_ad, jacobian_ref
  integer, parameter :: dp = real64
contains

  subroutine residual(n, dx, lambda, u, f)
    integer, intent(in) :: n
    real(dp), intent(in) :: dx, lambda
    real(dp), intent(in) :: u(n)
    real(dp), intent(out) :: f(n)
    real(dp) :: ul, ur
    integer :: i
    do i = 1, n
      ul = 0.0_dp
      ur = 0.0_dp
      if (i > 1) ul = u(i - 1)
      if (i < n) ur = u(i + 1)
      f(i) = (ul - 2.0_dp * u(i) + ur) / dx**2 + lambda * exp(u(i))
    end do
  end subroutine residual

  subroutine jacobian_vector_product_ad(n, dx, lambda, u, v, jv)
    use enzyme, only: enzyme_const, enzyme_dup, enzyme_fwddiff
    integer, intent(in) :: n
    real(dp), intent(in) :: dx, lambda
    real(dp), intent(in) :: u(n), v(n)
    real(dp), intent(out) :: jv(n)
    real(dp) :: f(n)
    f = 0.0_dp
    jv = 0.0_dp
    call enzyme_fwddiff(residual, enzyme_const, n, enzyme_const, dx, &
                        enzyme_const, lambda, enzyme_dup, u, v, &
                        enzyme_dup, f, jv)
  end subroutine jacobian_vector_product_ad

  subroutine jacobian_ad(n, dx, lambda, u, jac)
    integer, intent(in) :: n
    real(dp), intent(in) :: dx, lambda
    real(dp), intent(in) :: u(n)
    real(dp), intent(out) :: jac(n, n)
    real(dp) :: v(n), columns(n, 3)
    integer :: c, j

    ! Three colours for the tridiagonal sparsity pattern: propagate the
    ! vectors [1, 0, 0, 1, ...], [0, 1, 0, 0, 1, ...], [0, 0, 1, 0, 0, 1, ...]
    ! (one per residue class mod 3) and decompress. Column i has colour
    ! mod(i - 1, 3) + 1, and consecutive columns j-1, j, j+1 always have
    ! distinct colours, so each product recovers exactly one entry per row.
    ! Products are stored transposed so each row's three entries are read
    ! contiguously.
    jac = 0.0_dp
    do c = 1, 3
      v = 0.0_dp
      v(c::3) = 1.0_dp
      call jacobian_vector_product_ad(n, dx, lambda, u, v, columns(:, c))
    end do
    do j = 1, n
      c = mod(j - 1, 3) + 1
      jac(j, j) = columns(j, c)
      if (j > 1) jac(j, j - 1) = columns(j, mod(c + 1, 3) + 1)
      if (j < n) jac(j, j + 1) = columns(j, mod(c, 3) + 1)
    end do
  end subroutine jacobian_ad

  ! Reference implementation for the Jacobian
  subroutine jacobian_ref(n, dx, lambda, u, jac)
    integer, intent(in) :: n
    real(dp), intent(in) :: dx, lambda
    real(dp), intent(in) :: u(n)
    real(dp), intent(out) :: jac(n, n)
    integer :: i

    jac = 0.0_dp
    do i = 1, n
      jac(i, i) = -2.0_dp / dx**2 + lambda * exp(u(i))
      if (i > 1) jac(i, i - 1) = 1.0_dp / dx**2
      if (i < n) jac(i, i + 1) = 1.0_dp / dx**2
    end do
  end subroutine jacobian_ref
end module bratu_implicit_euler

program bratu_unsteady_assembled_timing
  use, intrinsic :: iso_fortran_env, only: int64
  use bratu_implicit_euler, only: dp, residual, jacobian_ad, jacobian_ref
  implicit none
  integer, parameter :: n = 200
  real(dp), parameter :: lambda = 1.0_dp
  integer :: args, i, repetition, repetitions, ios, row_unit
  integer(int64) :: start_count, end_count, clock_rate
  real(dp) :: dx, x(n), f(n), u_sample(n)
  real(dp) :: jac_ad(n, n), jac_ref(n, n), jac_acc
  real(dp) :: primal_acc, jac_ratio_sum
  real(dp), allocatable :: primal_times(:), ref_times(:), ad_times(:)
  character(len=32) :: repetitions_arg
  character(len=512) :: table_file

  repetitions = 9
  table_file = ""
  args = command_argument_count()
  if (args > 2) error stop "usage: bratu_unstead_assembled [repetitions] [table_file]"
  if (args >= 1) then
    call get_command_argument(1, repetitions_arg)
    read (repetitions_arg, *, iostat=ios) repetitions
    if (ios /= 0 .or. repetitions < 1) error stop "repetitions must be a positive integer"
  end if
  if (args == 2) then
    call get_command_argument(2, table_file)
  end if
  allocate (primal_times(repetitions), ref_times(repetitions), ad_times(repetitions))

  dx = 1.0_dp / (n + 1)
  x = [(real(i, dp) * dx, i = 1, n)]
  u_sample = 0.5_dp * sin(3.141592653589793_dp * x)

  ! Check the Enzyme Jacobian against the reference before timing
  call jacobian_ad(n, dx, lambda, u_sample, jac_ad)
  call jacobian_ref(n, dx, lambda, u_sample, jac_ref)
  if (maxval(abs(jac_ad - jac_ref)) * dx**2 > 1.0e-12_dp) then
    error stop "Enzyme Jacobian does not match the reference"
  end if
  primal_acc = 0.0_dp
  jac_acc = 0.0_dp
  call system_clock(count_rate=clock_rate)

  ! Time the primal calls
  do repetition = 1, repetitions
    call system_clock(start_count)
    call residual(n, dx, lambda, x, f)
    call system_clock(end_count)
    primal_times(repetition) = real(end_count - start_count, dp) / real(clock_rate, dp)
    primal_acc = primal_acc + sum(f)
  end do

  ! Time the reference Jacobian assembly calls
  do repetition = 1, repetitions
    call system_clock(start_count)
    call jacobian_ref(n, dx, lambda, u_sample, jac_ref)
    call system_clock(end_count)
    ref_times(repetition) = real(end_count - start_count, dp) / real(clock_rate, dp)
    jac_acc = jac_acc + sum(jac_ref)
  end do

  ! Time the Enzyme-differentiated (adjoint) Jacobian assembly calls
  jac_ratio_sum = 0.0_dp
  do repetition = 1, repetitions
    call system_clock(start_count)
    call jacobian_ad(n, dx, lambda, u_sample, jac_ad)
    call system_clock(end_count)
    ad_times(repetition) = real(end_count - start_count, dp) / real(clock_rate, dp)
    jac_ratio_sum = jac_ratio_sum + ad_times(repetition) / primal_times(repetition)
    jac_acc = jac_acc + sum(jac_ad)
  end do

  ! Guard against the optimizer removing the calls
  if (primal_acc == 0.0_dp) error stop "unexpected primal result"
  if (jac_acc == 0.0_dp) error stop "unexpected Jacobian result"
  if (maxval(abs(jac_ad - jac_ref)) * dx**2 > 1.0e-12_dp) then
    error stop "assembled Jacobians differ"
  end if

  write(*, "(a,l1)") "Jacobians agree: ", maxval(abs(jac_ad - jac_ref)) * dx**2 <= 1.0e-12_dp
  write(*, "(a,i0)") "repetitions: ", repetitions
  write(*, "(a40,es11.4)") "primal average wall time (s): ", sum(primal_times) / repetitions
  write(*, "(a40,es11.4)") "reference average wall time (s): ", sum(ref_times) / repetitions
  write(*, "(a40,es11.4)") "adjoint average wall time (s): ", sum(ad_times) / repetitions
  write(*, "(a40,es11.4)") "primal minimum wall time (s): ", minval(primal_times)
  write(*, "(a40,es11.4)") "reference minimum wall time (s): ", minval(ref_times)
  write(*, "(a40,es11.4)") "adjoint minimum wall time (s): ", minval(ad_times)
  write(*, "(a40,es11.4)") "average adjoint / reference time ratio: ", sum(ad_times) / sum(ref_times)
  write(*, "(a40,es11.4)") "average adjoint / primal time ratio: ", sum(ad_times) / sum(primal_times)
  write(*,*)
  write(*,*) "Table row:"
  write(*,"(a28,2(1x,'&',1x,i6),3(1x,'&',es11.4),2(1x,'&',sp,f7.2),1x,'\%\\')") "Bratu assembly", &
    3 * n, 3 * n, sum(primal_times) / repetitions, sum(ref_times) / repetitions, &
    sum(ad_times) / repetitions, (sum(ad_times) / sum(ref_times) - 1.0) * 100, (jac_ratio_sum / repetitions - 1.0) * 100
  if (len_trim(table_file) > 0) then
    open (newunit=row_unit, file=table_file, position="append", status="old", action="write", iostat=ios)
    if (ios /= 0) error stop "cannot open table file"
    write (row_unit, "(a28,2(1x,'&',1x,i6),3(1x,'&',es11.4),2(1x,'&',sp,f7.2),1x,'\%\\')") "Bratu assembly", &
      3 * n, 3 * n, sum(primal_times) / repetitions, sum(ref_times) / repetitions, &
      sum(ad_times) / repetitions, (sum(ad_times) / sum(ref_times) - 1.0) * 100, (jac_ratio_sum / repetitions - 1.0) * 100
    close (row_unit)
  end if

end program bratu_unsteady_assembled_timing

! CHECK: Jacobians agree: T
! CHECK: repetitions: 9
! CHECK: primal average wall time (s):
! CHECK: reference average wall time (s):
! CHECK: adjoint average wall time (s):
! CHECK: primal minimum wall time (s):
! CHECK: reference minimum wall time (s):
! CHECK: adjoint minimum wall time (s):
! CHECK: average adjoint / reference time ratio:
! CHECK: average adjoint / primal time ratio:
