! REQUIRES: fortran
! RUN: %if flangenzyme %{ %fc -O2 %loadFortran %loadFlangEnzyme %s -o %t2 && %t2 9 | FileCheck %s %}

! Timing benchmark for assembling the Jacobian of the Robertson chemical
! kinetics problem
!
!   y1' = -k1 y1 + k2 y2 y3
!   y2' =  k1 y1 - k2 y2 y3 - k3 y2^2
!   y3' =  k3 y2^2
!
! whose right-hand side Jacobian is assembled either column by column with
! Enzyme forward mode on the right-hand side routine (adjoint) or from a
! reference hand-derived formula. This mirrors what SUNDIALS' CVODE asks of
! a user JacFn callback when used with a dense direct linear solver:
! Enzyme differentiates the model, not the integrator. Only the Jacobian
! assembly is timed; the CVODE solve itself is not run. The Enzyme Jacobian
! is checked against the reference, and the primal run times the right-hand
! side evaluation itself.

module robertson_model
  use, intrinsic :: iso_c_binding, only: c_int64_t, c_double
  implicit none
  private
  public :: neq, rates, jacobian_ad, jacobian_ref
  integer(c_int64_t), parameter :: neq = 3
  real(c_double), parameter :: k1 = 0.04d0, k2 = 1.0d4, k3 = 3.0d7
contains

  subroutine rates(n, y, ydot)
    integer, intent(in) :: n
    real(c_double), intent(in) :: y(n)
    real(c_double), intent(out) :: ydot(n)

    ydot(1) = -k1 * y(1) + k2 * y(2) * y(3)
    ydot(3) = k3 * y(2)**2
    ydot(2) = -ydot(1) - ydot(3)
  end subroutine rates

  subroutine jacobian_ad(n, y, jac)
    use enzyme, only: enzyme_const, enzyme_dup, enzyme_fwddiff
    integer, intent(in) :: n
    real(c_double), intent(in) :: y(n)
    real(c_double), intent(out) :: jac(n, n)
    real(c_double) :: v(n), ydot(n), column(n)
    integer :: j

    do j = 1, n
      v = 0.0d0
      v(j) = 1.0d0
      ydot = 0.0d0
      column = 0.0d0
      call enzyme_fwddiff(rates, enzyme_const, n, enzyme_dup, y, v, &
                           enzyme_dup, ydot, column)
      jac(:, j) = column
    end do
  end subroutine jacobian_ad

  ! Reference implementation for the Jacobian
  subroutine jacobian_ref(n, y, jac)
    integer, intent(in) :: n
    real(c_double), intent(in) :: y(n)
    real(c_double), intent(out) :: jac(n, n)

    jac(1, :) = [-k1, k2 * y(3), k2 * y(2)]
    jac(2, :) = [k1, -k2 * y(3) - 2.0d0 * k3 * y(2), -k2 * y(2)]
    jac(3, :) = [0.0d0, 2.0d0 * k3 * y(2), 0.0d0]
  end subroutine jacobian_ref
end module robertson_model

program robertson_cvode_assembled
  use, intrinsic :: iso_c_binding, only: c_double
  use, intrinsic :: iso_fortran_env, only: int64
  use robertson_model, only: neq, rates, jacobian_ad, jacobian_ref
  implicit none
  integer :: args, repetition, repetitions, ios, row_unit
  integer(int64) :: start_count, end_count, clock_rate
  real(c_double) :: y(neq), ydot(neq), jac_ad(neq, neq), jac_ref(neq, neq)
  real(c_double) :: primal_acc, jac_acc, jac_abs_acc, jac_ratio_sum
  real(c_double), allocatable :: primal_times(:), ref_times(:), ad_times(:)
  character(len=32) :: repetitions_arg
  character(len=512) :: table_file

  repetitions = 9
  table_file = ""
  args = command_argument_count()
  if (args > 2) error stop "usage: robertson_cvode_assembled [repetitions] [table_file]"
  if (args >= 1) then
    call get_command_argument(1, repetitions_arg)
    read (repetitions_arg, *, iostat=ios) repetitions
    if (ios /= 0 .or. repetitions < 1) error stop "repetitions must be a positive integer"
  end if
  if (args == 2) then
    call get_command_argument(2, table_file)
  end if
  allocate (primal_times(repetitions), ref_times(repetitions), ad_times(repetitions))

  y = [0.9d0, 1.0d-5, 0.1d0]

  ! Check the Enzyme Jacobian against the reference before timing
  call jacobian_ad(int(neq), y, jac_ad)
  call jacobian_ref(int(neq), y, jac_ref)
  if (maxval(abs(jac_ad - jac_ref)) > 1.0d-12 * maxval(abs(jac_ref))) then
    error stop "Enzyme Jacobian does not match the reference"
  end if
  primal_acc = 0.0d0
  jac_acc = 0.0d0
  jac_abs_acc = 0.0d0
  call system_clock(count_rate=clock_rate)

  ! Time the primal (right-hand side) calls
  do repetition = 1, repetitions
    call system_clock(start_count)
    call rates(int(neq), y, ydot)
    call system_clock(end_count)
    primal_times(repetition) = real(end_count - start_count, c_double) / real(clock_rate, c_double)
    primal_acc = primal_acc + sum(ydot)
  end do

  ! Time the reference (hand-coded Jacobian) assembly calls
  do repetition = 1, repetitions
    call system_clock(start_count)
    call jacobian_ref(int(neq), y, jac_ref)
    call system_clock(end_count)
    ref_times(repetition) = real(end_count - start_count, c_double) / real(clock_rate, c_double)
    jac_acc = jac_acc + sum(jac_ref)
    jac_abs_acc = jac_abs_acc + sum(abs(jac_ref))
  end do

  ! Time the Enzyme-differentiated (adjoint) Jacobian assembly calls
  jac_ratio_sum = 0.0d0
  do repetition = 1, repetitions
    call system_clock(start_count)
    call jacobian_ad(int(neq), y, jac_ad)
    call system_clock(end_count)
    ad_times(repetition) = real(end_count - start_count, c_double) / real(clock_rate, c_double)
    jac_ratio_sum = jac_ratio_sum + ad_times(repetition) / primal_times(repetition)
    jac_acc = jac_acc + sum(jac_ad)
    jac_abs_acc = jac_abs_acc + sum(abs(jac_ad))
  end do

  ! Guard against the optimizer removing the calls
  if (primal_acc == 0.0d0) error stop "unexpected primal result"
  if (jac_abs_acc == 0.0d0) error stop "unexpected Jacobian result"
  if (maxval(abs(jac_ad - jac_ref)) > 1.0d-12 * maxval(abs(jac_ref))) then
    error stop "assembled Jacobians differ"
  end if

  write(*, "(a,l1)") "Jacobians agree: ", &
    maxval(abs(jac_ad - jac_ref)) <= 1.0d-12 * maxval(abs(jac_ref))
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
  write(*,"(a28,2(1x,'&',1x,i6),3(1x,'&',es11.4),2(1x,'&',sp,f7.2),1x,'\%\\')") "Robertson assembly", &
    int(neq), int(neq), sum(primal_times) / repetitions, sum(ref_times) / repetitions, &
    sum(ad_times) / repetitions, (sum(ad_times) / sum(ref_times) - 1.0) * 100, (jac_ratio_sum / repetitions - 1.0) * 100
  if (len_trim(table_file) > 0) then
    open (newunit=row_unit, file=table_file, position="append", status="old", action="write", iostat=ios)
    if (ios /= 0) error stop "cannot open table file"
    write (row_unit, "(a28,2(1x,'&',1x,i6),3(1x,'&',es11.4),2(1x,'&',sp,f7.2),1x,'\%\\')") "Robertson assembly", &
      int(neq), int(neq), sum(primal_times) / repetitions, sum(ref_times) / repetitions, &
      sum(ad_times) / repetitions, (sum(ad_times) / sum(ref_times) - 1.0) * 100, (jac_ratio_sum / repetitions - 1.0) * 100
    close (row_unit)
  end if
end program robertson_cvode_assembled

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
