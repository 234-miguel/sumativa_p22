DECLARE
    
    -- VARIABLE PARAMÉTRICA: año a informar (año anterior al actual)
    
    v_anio NUMBER := EXTRACT(YEAR FROM SYSDATE) - 1;

   
    --  VARRAY con tipos de transacción válidos
  
    TYPE t_tipos_trans IS VARRAY(2) OF NUMBER;
    v_tipos t_tipos_trans := t_tipos_trans(102, 103); 

    
    -- Registro PL/SQL para DETALLE
   
    TYPE r_detalle IS RECORD (
        numrun            CLIENTE.NUMRUN%TYPE,
        dvrun             CLIENTE.DVRUN%TYPE,
        nro_tarjeta       TARJETA_CLIENTE.NRO_TARJETA%TYPE,
        nro_transaccion   TRANSACCION_TARJETA_CLIENTE.NRO_TRANSACCION%TYPE,
        fecha_transaccion TRANSACCION_TARJETA_CLIENTE.FECHA_TRANSACCION%TYPE,
        tipo_transaccion  VARCHAR2(40),
        monto_transaccion NUMBER,
        aporte_sbif       NUMBER
    );

    v_det r_detalle;

   
    -- CURSOR 1: DETALLE DE TRANSACCIONES DEL AÑO
    
    CURSOR c_detalle IS
        SELECT c.numrun,
               c.dvrun,
               t.nro_tarjeta,
               t.nro_transaccion,
               t.fecha_transaccion,
               tp.nombre_tptran_tarjeta AS tipo_transaccion,
               t.monto_total_transaccion
        FROM transaccion_tarjeta_cliente t
        JOIN tarjeta_cliente tc ON tc.nro_tarjeta = t.nro_tarjeta
        JOIN cliente c ON c.numrun = tc.numrun
        JOIN tipo_transaccion_tarjeta tp 
             ON tp.cod_tptran_tarjeta = t.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM t.fecha_transaccion) = v_anio
          AND t.cod_tptran_tarjeta IN (102, 103)
        ORDER BY t.fecha_transaccion, c.numrun;

    
    -- CURSOR 2 PARAMÉTRICO: RESUMEN MENSUAL
   
    CURSOR c_resumen(p_mes NUMBER) IS
        SELECT TO_CHAR(fecha_transaccion, 'MMYYYY') mes_anno,
               tp.nombre_tptran_tarjeta tipo_transaccion,
               SUM(monto_total_transaccion) total_monto
        FROM transaccion_tarjeta_cliente t
        JOIN tipo_transaccion_tarjeta tp
             ON tp.cod_tptran_tarjeta = t.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM fecha_transaccion) = v_anio
          AND EXTRACT(MONTH FROM fecha_transaccion) = p_mes
          AND t.cod_tptran_tarjeta IN (102, 103)
        GROUP BY TO_CHAR(fecha_transaccion, 'MMYYYY'),
                 tp.nombre_tptran_tarjeta
        ORDER BY mes_anno, tipo_transaccion;

    
    -- VARIABLES DE CONTROL
    
    v_aporte     NUMBER;
    v_contador   NUMBER := 0;
    v_total      NUMBER := 0;

    
    -- EXCEPCIONES
    
    e_tramo_no_encontrado EXCEPTION; 

BEGIN
    
    -- LIMPIEZA DE TABLAS DESTINO
    
    EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';

    
    -- TOTAL DE REGISTROS A PROCESAR
    
    SELECT COUNT(*)
    INTO v_total
    FROM transaccion_tarjeta_cliente
    WHERE EXTRACT(YEAR FROM fecha_transaccion) = v_anio
      AND cod_tptran_tarjeta IN (102, 103);

    
    -- PROCESO DETALLE
   
    FOR r IN c_detalle LOOP
        BEGIN
            SAVEPOINT sp_detalle;

            v_det.numrun            := r.numrun;
            v_det.dvrun             := r.dvrun;
            v_det.nro_tarjeta       := r.nro_tarjeta;
            v_det.nro_transaccion   := r.nro_transaccion;
            v_det.fecha_transaccion := r.fecha_transaccion;
            v_det.tipo_transaccion  := r.tipo_transaccion;
            v_det.monto_transaccion := ROUND(r.monto_total_transaccion);

           
            -- CÁLCULO DEL APORTE SBIF 
           
            BEGIN
                SELECT ROUND(v_det.monto_transaccion * (porc_aporte_sbif / 100))
                INTO v_aporte
                FROM tramo_aporte_sbif
                WHERE v_det.monto_transaccion
                      BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    RAISE e_tramo_no_encontrado;
            END;

            v_det.aporte_sbif := v_aporte;

            
            -- INSERT DETALLE
            
            INSERT INTO detalle_aporte_sbif
            VALUES (
                v_det.numrun,
                v_det.dvrun,
                v_det.nro_tarjeta,
                v_det.nro_transaccion,
                v_det.fecha_transaccion,
                v_det.tipo_transaccion,
                v_det.monto_transaccion,
                v_det.aporte_sbif
            );

            v_contador := v_contador + 1;

        EXCEPTION
            WHEN e_tramo_no_encontrado THEN
                ROLLBACK TO sp_detalle;
            WHEN OTHERS THEN
                ROLLBACK TO sp_detalle;
        END;
    END LOOP;

    
    -- PROCESO RESUMEN
   
    FOR m IN 1..12 LOOP
        FOR r2 IN c_resumen(m) LOOP
            INSERT INTO resumen_aporte_sbif
            VALUES (
                r2.mes_anno,
                r2.tipo_transaccion,
                ROUND(r2.total_monto),
                ROUND(r2.total_monto * 0.01)
            );
        END LOOP;
    END LOOP;

   
    -- CONFIRMACIÓN FINAL
   
    IF v_contador = v_total THEN
        COMMIT;
        DBMS_OUTPUT.PUT_LINE('Proceso ejecutado correctamente');
    ELSE
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('Error en el procesamiento');
    END IF;

END;
/