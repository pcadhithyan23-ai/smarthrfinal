-- SmartHr v0.4 Phase 109: retain approval/payment flow; remove cancellation action.
-- Existing historical Cancelled rows are retained for audit/history. New cancel
-- requests through extra_action are rejected.
BEGIN;
CREATE OR REPLACE FUNCTION public.extra_action(p_id uuid,p_action text,p_reference text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE e public.payroll_extra_payments%ROWTYPE; i public.payroll_items%ROWTYPE;
BEGIN
  IF NOT public.hr_letters_admin() THEN RAISE EXCEPTION 'Not authorized'; END IF;
  SELECT * INTO STRICT e FROM public.payroll_extra_payments WHERE id=p_id FOR UPDATE;
  IF p_action='approve' AND e.status='Pending' THEN
    UPDATE public.payroll_extra_payments SET status='Approved' WHERE id=p_id;
  ELSIF p_action='link' AND e.status='Approved' AND e.mode='With salary' AND e.item_id IS NULL THEN
    SELECT pi.* INTO STRICT i FROM public.payroll_items pi
      JOIN public.payroll_runs r ON r.id=pi.run_id
      WHERE pi.employee_id=e.employee_id AND r.pay_month=e.period AND r.status='draft'
      FOR UPDATE OF pi;
    PERFORM public.payroll_adjust(i.id,coalesce(i.bonus,0)+e.amount,coalesce(i.overtime_pay,0),coalesce(i.deductions,0));
    UPDATE public.payroll_extra_payments SET item_id=i.id WHERE id=p_id;
  ELSIF p_action='pay' AND e.status='Approved' AND e.mode='Separate' AND length(trim(coalesce(p_reference,'')))>0 THEN
    UPDATE public.payroll_extra_payments SET status='Paid',paid_at=now(),payment_reference=p_reference WHERE id=p_id;
    INSERT INTO public.smarthr_notifications(recipient_id,title,body,event_type)
      VALUES(e.employee_id,e.kind||' payment','Your payment has been confirmed. Open My Payslips.','payroll_extra');
  ELSE
    RAISE EXCEPTION 'Action not available';
  END IF;
END; $$;
REVOKE ALL ON FUNCTION public.extra_action(uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.extra_action(uuid,text,text) TO authenticated;
COMMIT;
