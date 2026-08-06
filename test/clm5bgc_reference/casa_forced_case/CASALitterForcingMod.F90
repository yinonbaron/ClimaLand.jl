module CASALitterForcingMod

  use shr_kind_mod                       , only : r8 => shr_kind_r8
  use abortutils                         , only : endrun
  use clm_time_manager                   , only : get_curr_date
  use clm_varpar                         , only : nlevdecomp, ndecomp_pools
  use landunit_varcon                    , only : istsoil
  use ColumnType                         , only : col
  use GridcellType                       , only : grc
  use LandunitType                       , only : lun
  use SoilBiogeochemCarbonFluxType       , only : soilbiogeochem_carbonflux_type
  use SoilBiogeochemCarbonStateType      , only : soilbiogeochem_carbonstate_type
  use SoilBiogeochemExternalInputMod     , only : ext_direct_c_col
  use SoilStateType                      , only : soilstate_type
  use decompMod                          , only : bounds_type

  implicit none
  private

  character(len=*), parameter :: forcing_file = 'casa_litter_forcing.dat'
  character(len=*), parameter :: forcing_magic = 'CLIMALAND_CASA_LITTER_V1'
  integer, parameter :: seconds_per_day = 86400
  integer, parameter :: days_before_month(12) = &
       [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]

  logical, save :: loaded = .false.
  logical, save :: saved_valid = .false.
  integer, save :: nsite, nlayer, npool, nrecord, interval_seconds
  integer, allocatable, save :: site_gridcell(:)
  real(r8), allocatable, save :: record_time(:)
  real(r8), allocatable, save :: transported_input(:,:,:,:)
  real(r8), allocatable, save :: post_transport_state(:,:,:)

  public :: casa_litter_forced_column
  public :: casa_litter_history_init
  public :: casa_litter_replace_transported
  public :: casa_litter_save_post_transport
  public :: casa_litter_restore_post_transport

contains

  subroutine casa_litter_history_init(bounds, soil_state)
    use histFileMod, only : hist_addfld2d
    type(bounds_type), intent(in) :: bounds
    type(soilstate_type), intent(inout) :: soil_state
    real(r8), pointer :: field(:,:)

    field => soil_state%cellsand_col(:,1:nlevdecomp)
    call hist_addfld2d(fname='PCT_SAND_vr', units='percent', type2d='levsoi', &
         avgflag='A', long_name='soil sand fraction used by CLM5BGC', &
         ptr_col=field, default='inactive')
    field => soil_state%cellclay_col(:,1:nlevdecomp)
    call hist_addfld2d(fname='PCT_CLAY_vr', units='percent', type2d='levsoi', &
         avgflag='A', long_name='soil clay fraction used by CLM5BGC', &
         ptr_col=field, default='inactive')
  end subroutine casa_litter_history_init

  subroutine ensure_loaded()
    character(len=64) :: magic
    integer :: unit, status

    if (loaded) return
    open(newunit=unit, file=forcing_file, status='old', action='read', &
         form='formatted', iostat=status)
    if (status /= 0) call endrun(msg='cannot open '//forcing_file)
    read(unit, '(a)', iostat=status) magic
    if (status /= 0 .or. trim(magic) /= forcing_magic) &
         call endrun(msg='invalid CASA litter forcing header')
    read(unit, *, iostat=status) nsite, nlayer, npool, nrecord, interval_seconds
    if (status /= 0 .or. nsite /= 4 .or. nlayer /= nlevdecomp .or. &
         npool /= ndecomp_pools .or. interval_seconds /= 1800) &
         call endrun(msg='invalid CASA litter forcing dimensions')
    allocate(site_gridcell(nsite), record_time(nrecord))
    allocate(transported_input(nsite, nlayer, npool, nrecord))
    read(unit, *, iostat=status) site_gridcell
    if (status == 0) read(unit, *, iostat=status) record_time
    if (status == 0) read(unit, *, iostat=status) transported_input
    close(unit)
    if (status /= 0) call endrun(msg='incomplete CASA litter forcing data')
    loaded = .true.
  end subroutine ensure_loaded

  integer function forced_site(c)
    integer, intent(in) :: c
    integer :: g, site

    call ensure_loaded()
    forced_site = 0
    if (lun%itype(col%landunit(c)) /= istsoil) return
    g = grc%gindex(col%gridcell(c))
    do site = 1, nsite
       if (g == site_gridcell(site)) then
          forced_site = site
          return
       end if
    end do
  end function forced_site

  logical function casa_litter_forced_column(c)
    integer, intent(in) :: c
    casa_litter_forced_column = forced_site(c) > 0
  end function casa_litter_forced_column

  integer function current_record()
    integer :: year, month, day, time_of_day, elapsed

    call get_curr_date(year, month, day, time_of_day)
    elapsed = (days_before_month(month) + day - 1) * seconds_per_day + time_of_day
    if (mod(elapsed, interval_seconds) /= 0) &
         call endrun(msg='CLM clock is not aligned with CASA litter tape')
    current_record = elapsed / interval_seconds
    if (current_record < 1 .or. current_record > nrecord) &
         call endrun(msg='CLM clock is outside CASA litter tape')
    if (abs(record_time(current_record) - real(elapsed, r8)) > 0.5_r8) &
         call endrun(msg='CASA litter record endpoint does not match CLM clock')
  end function current_record

  subroutine casa_litter_replace_transported(num_soilc, filter_soilc, &
       carbon_flux, dt)
    integer, intent(in) :: num_soilc
    integer, intent(in) :: filter_soilc(:)
    type(soilbiogeochem_carbonflux_type), intent(inout) :: carbon_flux
    real(r8), intent(in) :: dt
    integer :: c, fc, site, record

    call ensure_loaded()
    record = current_record()
    do fc = 1, num_soilc
       c = filter_soilc(fc)
       site = forced_site(c)
       if (site > 0) then
          carbon_flux%decomp_cpools_sourcesink_col(c,1:nlayer,1:npool) = &
               transported_input(site,:,:,record) * 1000._r8 * dt
       end if
    end do
  end subroutine casa_litter_replace_transported

  subroutine casa_litter_save_post_transport(bounds, carbon_state)
    type(bounds_type), intent(in) :: bounds
    type(soilbiogeochem_carbonstate_type), intent(in) :: carbon_state
    integer :: c

    if (.not. allocated(post_transport_state)) &
         allocate(post_transport_state(bounds%begc:bounds%endc, nlevdecomp, ndecomp_pools))
    do c = bounds%begc, bounds%endc
       if (casa_litter_forced_column(c)) then
          post_transport_state(c,:,:) = &
               carbon_state%decomp_cpools_vr_col(c,1:nlevdecomp,1:ndecomp_pools)
       end if
    end do
    saved_valid = .true.
  end subroutine casa_litter_save_post_transport

  subroutine casa_litter_restore_post_transport(bounds, carbon_state)
    type(bounds_type), intent(in) :: bounds
    type(soilbiogeochem_carbonstate_type), intent(inout) :: carbon_state
    integer :: c

    if (.not. saved_valid) &
         call endrun(msg='CASA litter post-transport state was not saved')
    do c = bounds%begc, bounds%endc
       if (casa_litter_forced_column(c)) then
          carbon_state%decomp_cpools_vr_col(c,1:nlevdecomp,1:ndecomp_pools) = &
               post_transport_state(c,:,:)
          ext_direct_c_col(c,1:nlevdecomp,1:ndecomp_pools) = 0._r8
       end if
    end do
    saved_valid = .false.
  end subroutine casa_litter_restore_post_transport

end module CASALitterForcingMod
