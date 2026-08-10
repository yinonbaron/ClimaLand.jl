program stage_c_microdriver
  use iso_fortran_env, only : int64
  use classicParams, only : ilg, ignd, icc, iccp1, iccp2, c_switch, &
                            bsratelt, bsratesc, bsratesc_peat, tanhq10, &
                            bsratelt_g, bsratesc_g, r_depthredu, tcrit, frozered, &
                            bsratelt_moss, bsratesc_moss, humicfac, humicfac_bg, &
                            humicfacmoss, rmortmoss, dctmin, dcbaset, &
                            cryodiffus, biodiffus, kterm
  use heterotrophicRespirationMod, only : heterotrophicRespiration, updatePoolsHetResp
  use mossMod, only : updateMossC
  use soilCProcesses, only : turbation
  use peatlandsMod, only : peatDayEnd, peatStorage, peatDepth
  implicit none

  integer :: j, k
  character(32) :: case_name
  integer :: ipeatland_code, imoss_code
  integer :: sort(icc), isand(ilg,ignd)
  character(8) :: peatlandType(ilg), mossPresent(ilg)
  character(6), parameter :: useTracer = 'None'
  logical, parameter :: leapnow = .false.
  logical :: useStaticPeatDep
  integer, parameter :: spinfast = 1
  real :: fcancmx(ilg,icc), fg(ilg), litrmass(ilg,iccp2,ignd), soilcmas(ilg,iccp2,ignd)
  real :: delzw(ilg,ignd), thpor(ilg,ignd), tbar(ilg,ignd), psisat(ilg,ignd)
  real :: thliq(ilg,ignd), bi(ilg,ignd), thice(ilg,ignd), zbotw(ilg,ignd)
  real :: zbot(ignd), wtable(ilg), peatdep(ilg), soildpth(ilg)
  real :: litrmsmoss(ilg,ignd), upMossSoilC(ilg,ignd), Cmossmas(ilg), peatSoilC(ilg)
  real :: tracerLitrMass(ilg,iccp2,ignd), tracerSoilCMass(ilg,iccp2,ignd)
  real :: tracerMossLitrMass(ilg), tracerMossCMass(ilg)
  real :: ltresveg(ilg,iccp2,ignd), scresveg(ilg,iccp2,ignd)
  real :: litresmoss(ilg,ignd), socres_peat(ilg), socres_moss(ilg,ignd)
  real :: resoxic(ilg), resanoxic(ilg), ltResTracer(ilg,iccp2,ignd)
  real :: sCResTracer(ilg,iccp2,ignd), litResMossTracer(ilg), soCResPeatTracer(ilg)
  real :: rmrveg(ilg,icc), rmr(ilg)
  real :: hetrsveg(ilg,iccp1), litres(ilg), socres(ilg), hetrores(ilg)
  real :: humtrsvg(ilg,iccp2,ignd), soilresp(ilg), humiftrs(ilg)
  real :: litrfallmoss(ilg), ltrestepmoss(ilg,ignd), humstepmoss(ilg,ignd), socrestep(ilg)
  real :: nppmosstep(ilg)
  real :: before_litrmass(ilg,iccp2,ignd), before_soilcmas(ilg,iccp2,ignd)
  real :: before_Cmossmas(ilg), before_litrmsmoss(ilg,ignd), before_peatSoilC(ilg)
  real :: before_upMossSoilC(ilg,ignd), after_pool_peatSoilC(ilg)
  real :: reset_correction(ilg), actlyr(ilg)
  real :: before_turb_litter(ilg,iccp2,ignd), before_turb_soil(ilg,iccp2,ignd)
  real :: turb_litter_delta(ilg,iccp2,ignd), turb_soil_delta(ilg,iccp2,ignd)

  if (ilg /= 1 .or. ignd /= 20 .or. icc /= 12) error stop 'unexpected compiled dimensions'

  bsratelt = [0.3597, 0.3084, 0.0, 0.7322, 0.9489, 0.8, 0.6, 0.6, 0.0, 0.3481, 0.6701, 0.526, 0.4453, 0.5986, 0.0]
  bsratesc = [0.0281, 0.0135, 0.0, 0.0205, 0.012, 0.0137, 0.035, 0.035, 0.0, 0.0155, 0.0076, 0.0125, 0.0125, 0.0125, 0.0]
  bsratesc_peat = [0.026, 0.026, 0.0, 0.0208, 0.0208, 0.0208, 0.035, 0.035, 0.0, 0.0125, 0.0125, 0.0125, 0.026, 0.026, 0.0]
  tanhq10 = [2.16, 0.67, 0.075, 28.1]
  bsratelt_g = 0.5605
  bsratesc_g = 0.02258
  r_depthredu = 8.3
  tcrit = -1.0
  frozered = 0.1
  bsratelt_moss = [0.2, 0.5605]
  bsratesc_moss = [0.0, 0.02258]
  humicfac = [0.58, 0.47, 0.0, 0.44, 0.33, 0.68, 0.1, 0.1, 0.0, 0.26, 0.55, 0.42, 0.42, 0.42, 0.0]
  humicfac_bg = 0.45
  humicfacmoss = [2.0, 1.2]
  rmortmoss = [0.7, 0.7]
  dctmin = 269.0
  dcbaset = 283.0
  c_switch%turbationON = .true.

  sort = [1, 2, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14]
  peatlandType = 'Bog'
  mossPresent = 'Sphagnum'
  fcancmx = 0.0
  fcancmx(1,1) = 0.65
  fcancmx(1,2) = 0.20
  fg = 0.15
  isand = 0
  wtable = 0.25
  nppmosstep = 0.00125
  Cmossmas = 0.05
  peatdep = 4.442978444578085
  soildpth = peatdep
  peatSoilC(1) = peatStorage(peatdep(1))

  zbot = [0.1, 0.2, 0.30000000000000004, 0.4, 0.5, 0.6, 0.7, &
          0.7999999999999999, 0.8999999999999999, 0.9999999999999999, &
          1.2, 1.5, 1.9, 2.4, 3.4, 6.4, 11.4, 26.4, 56.4, 61.4]
  zbotw(1,:) = [0.1, 0.2, 0.30000000000000004, 0.4, 0.5, 0.6, 0.7, &
                0.7999999999999999, 0.8999999999999999, 0.9999999999999999, &
                1.2, 1.5, 1.9, 2.4, 3.4, 4.442978444578085, 6.4, &
                11.399999999999999, 26.4, 56.4]
  delzw(1,:) = [0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1, &
                0.2, 0.3, 0.4, 0.5, 1.0, 1.0429784445780843, 0.0, 0.0, 0.0, 0.0]

  do k = 1,ignd
    tbar(1,k) = 278.5 + 0.31 * real(k)
    thpor(1,k) = 0.82 - 0.004 * real(k)
    thliq(1,k) = 0.58 - 0.003 * real(k)
    thice(1,k) = 0.0
    psisat(1,k) = 0.12 + 0.002 * real(k)
    bi(1,k) = 2.1 + 0.01 * real(k)
    litrmsmoss(1,k) = 0.18 / real(k)
    upMossSoilC(1,k) = 0.27 / real(k)
    do j = 1,iccp2
      litrmass(1,j,k) = 0.03 + 0.0017 * real(j) + 0.00031 * real(k)
      soilcmas(1,j,k) = 0.71 + 0.011 * real(j) + 0.0019 * real(k)
    end do
  end do
  cryodiffus = 1.26873e-06
  biodiffus = 3.57059e-07
  kterm = 3.0
  actlyr = 0.6
  useStaticPeatDep = .true.
  isand(1,17:20) = -3

  call get_command_argument(1, case_name)
  select case (trim(case_name))
  case ('dynamic_bog_sphagnum')
    ipeatland_code = 1
    imoss_code = 1
    peatlandType = 'Bog'
    mossPresent = 'Sphagnum'
    wtable = 0.25
    nppmosstep = 0.00125
    Cmossmas = 0.05
    actlyr = 0.4
    useStaticPeatDep = .false.
  case ('fen_sphagnum')
    ipeatland_code = 2
    imoss_code = 1
    peatlandType = 'Fen'
    mossPresent = 'Sphagnum'
    wtable = 0.35
    nppmosstep = 0.0011
    Cmossmas = 0.06
    actlyr = 0.4
  case ('feather_upland')
    ipeatland_code = 0
    imoss_code = 2
    peatlandType = 'None'
    mossPresent = 'Feather'
    wtable = 0.75
    nppmosstep = 0.0009
    Cmossmas = 0.04
    peatdep = 0.0
    peatSoilC = 0.0
    actlyr = 1.4
  case ('no_moss_mineral')
    ipeatland_code = 0
    imoss_code = 0
    peatlandType = 'None'
    mossPresent = 'None'
    wtable = 1.2
    nppmosstep = 0.0
    Cmossmas = 0.0
    litrmsmoss = 0.0
    upMossSoilC = 0.0
    peatdep = 0.0
    peatSoilC = 0.0
    actlyr = 0.6
  case default
    error stop 'case must be dynamic_bog_sphagnum, fen_sphagnum, feather_upland, or no_moss_mineral'
  end select

  rmrveg = 0.0
  rmrveg(1,1) = 0.17
  rmrveg(1,2) = 0.09
  rmr = 0.23
  tracerLitrMass = 0.0
  tracerSoilCMass = 0.0
  tracerMossLitrMass = 0.0
  tracerMossCMass = 0.0
  socres_peat = 0.0

  before_litrmass = litrmass
  before_soilcmas = soilcmas
  before_Cmossmas = Cmossmas
  before_litrmsmoss = litrmsmoss
  before_peatSoilC = peatSoilC
  before_upMossSoilC = upMossSoilC

  call emit_header()
  call emit_state('pre', before_litrmass, before_soilcmas, before_Cmossmas, &
                  before_litrmsmoss, before_peatSoilC, before_upMossSoilC)
  call emit_vector('forcing.wtable', wtable)
  call emit_vector('forcing.nppmosstep', nppmosstep)
  call emit_vector('static.peatdep', peatdep)
  call emit_vector('static.soildpth', soildpth)
  call emit_matrix('static.delzw', delzw)
  call emit_matrix('static.zbotw', zbotw)
  call emit_plain_vector('static.zbot', zbot)
  call emit_matrix_short('input.fcancmx', fcancmx)
  call emit_vector('input.fg', fg)
  call emit_matrix('input.tbar', tbar)
  call emit_matrix('input.thpor', thpor)
  call emit_matrix('input.thliq', thliq)
  call emit_matrix('input.thice', thice)
  call emit_matrix('input.psisat', psisat)
  call emit_matrix('input.bi', bi)
  call emit_matrix_short('input.rmrveg', rmrveg)
  call emit_vector('input.rmr', rmr)
  call emit_vector('input.actlyr', actlyr)
  write(*,'(A,1X,I0,1X,I0,1X,I0,1X,I0)') 'input.useStaticPeatDep', 1, 0, 0, merge(1,0,useStaticPeatDep)
  write(*,'(A,1X,I0,1X,I0,1X,I0,1X,I0)') 'input.ipeatland', 1, 0, 0, ipeatland_code
  write(*,'(A,1X,I0,1X,I0,1X,I0,1X,I0)') 'input.imoss', 1, 0, 0, imoss_code
  do k = 1,ignd
    write(*,'(A,1X,I0,1X,I0,1X,I0,1X,I0)') 'input.isand', 1, 0, k, isand(1,k)
  end do
  do j = 1,icc
    write(*,'(A,1X,I0,1X,I0,1X,I0,1X,I0)') 'input.sort', 0, j, 0, sort(j)
  end do
  call emit_plain_vector('parameter.bsratelt', bsratelt)
  call emit_plain_vector('parameter.bsratesc', bsratesc)
  call emit_plain_vector('parameter.bsratesc_peat', bsratesc_peat)
  call emit_plain_vector('parameter.tanhq10', tanhq10)
  call emit_plain_vector('parameter.bsratelt_moss', bsratelt_moss)
  call emit_plain_vector('parameter.bsratesc_moss', bsratesc_moss)
  call emit_plain_vector('parameter.humicfac', humicfac)
  call emit_plain_vector('parameter.humicfacmoss', humicfacmoss)
  call emit_plain_vector('parameter.rmortmoss', rmortmoss)
  call emit_one('parameter.bsratelt_g', 0, 0, 0, bsratelt_g)
  call emit_one('parameter.bsratesc_g', 0, 0, 0, bsratesc_g)
  call emit_one('parameter.r_depthredu', 0, 0, 0, r_depthredu)
  call emit_one('parameter.tcrit', 0, 0, 0, tcrit)
  call emit_one('parameter.frozered', 0, 0, 0, frozered)
  call emit_one('parameter.humicfac_bg', 0, 0, 0, humicfac_bg)
  call emit_one('parameter.dctmin', 0, 0, 0, dctmin)
  call emit_one('parameter.dcbaset', 0, 0, 0, dcbaset)

  call heterotrophicRespiration(1, 1, ilg, peatlandType, mossPresent, fcancmx, &
       litrmass, soilcmas, delzw, thpor, tbar, psisat, thliq, sort, bi, isand, thice, &
       fg, litrmsmoss, upMossSoilC, peatdep, wtable, zbotw, useTracer, tracerLitrMass, &
       tracerSoilCMass, tracerMossLitrMass, ltresveg, scresveg, litresmoss, socres_peat, &
       socres_moss, resoxic, resanoxic, ltResTracer, sCResTracer, litResMossTracer, &
       soCResPeatTracer)

  call emit_cube('respiration.ltresveg', ltresveg)
  call emit_cube('respiration.scresveg', scresveg)
  call emit_matrix('respiration.litresmoss', litresmoss)
  call emit_vector('respiration.socres_peat', socres_peat)
  call emit_matrix('respiration.socres_moss', socres_moss)
  call emit_vector('respiration.resoxic', resoxic)
  call emit_vector('respiration.resanoxic', resanoxic)

  call updatePoolsHetResp(1, 1, ilg, fcancmx, ltresveg, scresveg, peatlandType, &
       mossPresent, fg, litresmoss, socres_peat, socres_moss, sort, spinfast, rmrveg, &
       rmr, leapnow, useTracer, ltResTracer, sCResTracer, litResMossTracer, &
       soCResPeatTracer, litrmass, soilcmas, Cmossmas, litrmsmoss, peatSoilC, &
       upMossSoilC, tracerLitrMass, tracerSoilCMass, tracerMossCMass, hetrsveg, &
       litres, socres, hetrores, humtrsvg, soilresp, humiftrs, litrfallmoss, &
       ltrestepmoss, humstepmoss, socrestep)

  after_pool_peatSoilC = peatSoilC
  call emit_state('after_pool', litrmass, soilcmas, Cmossmas, litrmsmoss, peatSoilC, upMossSoilC)
  call emit_cube('pool_flux.humtrsvg', humtrsvg)
  call emit_vector('pool_flux.litrfallmoss', litrfallmoss)
  call emit_matrix('pool_flux.ltrestepmoss', ltrestepmoss)
  call emit_matrix('pool_flux.humstepmoss', humstepmoss)
  call emit_vector('pool_flux.socrestep', socrestep)
  call emit_matrix_short('pool_flux.hetrsveg', hetrsveg)
  call emit_vector('pool_flux.litres', litres)
  call emit_vector('pool_flux.socres', socres)
  call emit_vector('pool_flux.hetrores', hetrores)
  call emit_vector('pool_flux.soilresp', soilresp)
  call emit_vector('pool_flux.humiftrs', humiftrs)

  before_turb_litter = litrmass
  before_turb_soil = soilcmas
  if (c_switch%turbationON .and. peatlandType(1) == 'None') then
    call turbation(1, 1, zbotw, isand, actlyr, spinfast, peatlandType, litrmass, soilcmas)
  end if
  turb_litter_delta = litrmass - before_turb_litter
  turb_soil_delta = soilcmas - before_turb_soil
  call emit_cube('before_turbation.litrmass', before_turb_litter)
  call emit_cube('before_turbation.soilcmas', before_turb_soil)
  call emit_cube('after_turbation.litrmass', litrmass)
  call emit_cube('after_turbation.soilcmas', soilcmas)
  call emit_cube('turbation_delta.litrmass', turb_litter_delta)
  call emit_cube('turbation_delta.soilcmas', turb_soil_delta)

  if (mossPresent(1) /= 'None') call updateMossC(Cmossmas, nppmosstep, litrfallmoss)
  call emit_vector('after_moss.Cmossmas', Cmossmas)

  reset_correction = 0.0
  if (peatlandType(1) /= 'None') then
    if (useStaticPeatDep) then
      peatdep = soildpth
      peatSoilC(1) = peatStorage(peatdep(1))
      reset_correction = peatSoilC - after_pool_peatSoilC
    else
      peatdep(1) = peatDepth(peatSoilC(1))
    end if
    call peatDayEnd(1, 1, delzw, peatdep, soildpth, zbot)
  end if
  call emit_vector('final_reset.peatSoilC_before', after_pool_peatSoilC)
  call emit_vector('final_reset.correction', reset_correction)
  call emit_vector('final_reset.peatSoilC_after', peatSoilC)
  call emit_vector('final_geometry.peatdep', peatdep)
  call emit_vector('final_geometry.soildpth', soildpth)
  call emit_matrix('final_geometry.delzw', delzw)
  call emit_state('final', litrmass, soilcmas, Cmossmas, litrmsmoss, peatSoilC, upMossSoilC)

contains

  subroutine emit_header()
    print '(A)', 'schema classic_stage_c_branch_oracle_v2'
    print '(A,1X,A)', 'case', trim(case_name)
    print '(A,1X,I0)', 'ipeatland', ipeatland_code
    print '(A,1X,I0)', 'imoss', imoss_code
    print '(A,1X,A)', 'peatlandType', trim(peatlandType(1))
    print '(A,1X,A)', 'mossPresent', trim(mossPresent(1))
    print '(A,1X,L1)', 'useStaticPeatDep', useStaticPeatDep
    print '(A)', 'fixture one_tile_twenty_layer_stage_c_branch_case'
    print '(A)', 'real_format decimal_es26.17e3_and_ieee754_hex64'
    print '(A)', 'leapnow false'
    print '(A)', 'spinfast 1'
  end subroutine emit_header

  subroutine emit_one(name, i, j, k, x)
    character(*), intent(in) :: name
    integer, intent(in) :: i, j, k
    real, intent(in) :: x
    integer(int64) :: bits
    bits = transfer(x, bits)
    write(*,'(A,1X,I0,1X,I0,1X,I0,1X,ES26.17E3,1X,Z16.16)') trim(name), i, j, k, x, bits
  end subroutine emit_one

  subroutine emit_vector(name, a)
    character(*), intent(in) :: name
    real, intent(in) :: a(:)
    integer :: i
    do i = 1,size(a); call emit_one(name,i,0,0,a(i)); end do
  end subroutine emit_vector

  subroutine emit_plain_vector(name, a)
    character(*), intent(in) :: name
    real, intent(in) :: a(:)
    integer :: k
    do k = 1,size(a); call emit_one(name,0,0,k,a(k)); end do
  end subroutine emit_plain_vector

  subroutine emit_matrix(name, a)
    character(*), intent(in) :: name
    real, intent(in) :: a(:,:)
    integer :: i, k
    do k = 1,size(a,2); do i = 1,size(a,1); call emit_one(name,i,0,k,a(i,k)); end do; end do
  end subroutine emit_matrix

  subroutine emit_matrix_short(name, a)
    character(*), intent(in) :: name
    real, intent(in) :: a(:,:)
    integer :: i, j
    do j = 1,size(a,2); do i = 1,size(a,1); call emit_one(name,i,j,0,a(i,j)); end do; end do
  end subroutine emit_matrix_short

  subroutine emit_cube(name, a)
    character(*), intent(in) :: name
    real, intent(in) :: a(:,:,:)
    integer :: i, j, k
    do k = 1,size(a,3); do j = 1,size(a,2); do i = 1,size(a,1)
      call emit_one(name,i,j,k,a(i,j,k))
    end do; end do; end do
  end subroutine emit_cube

  subroutine emit_state(prefix, litter, soil, moss, moss_litter, peat, upland_moss_soil)
    character(*), intent(in) :: prefix
    real, intent(in) :: litter(:,:,:), soil(:,:,:), moss(:), moss_litter(:,:), peat(:), upland_moss_soil(:,:)
    call emit_cube(trim(prefix)//'.litrmass', litter)
    call emit_cube(trim(prefix)//'.soilcmas', soil)
    call emit_vector(trim(prefix)//'.Cmossmas', moss)
    call emit_matrix(trim(prefix)//'.litrmsmoss', moss_litter)
    call emit_vector(trim(prefix)//'.peatSoilC', peat)
    call emit_matrix(trim(prefix)//'.upMossSoilC', upland_moss_soil)
  end subroutine emit_state

end program stage_c_microdriver

subroutine errorHandler(routine, code)
  implicit none
  character(*), intent(in) :: routine
  integer, intent(in) :: code
  write(*,'(A,1X,A,1X,I0)') 'ERROR_HANDLER', trim(routine), code
  error stop code
end subroutine errorHandler
