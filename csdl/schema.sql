--
-- PostgreSQL database dump
--


-- Dumped from database version 17.9
-- Dumped by pg_dump version 17.9

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS '';


--
-- Name: vector; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS vector WITH SCHEMA public;


--
-- Name: EXTENSION vector; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION vector IS 'vector data type and ivfflat and hnsw access methods';


--
-- Name: fn_clean_variant_from_shelves(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_clean_variant_from_shelves() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    r RECORD;
    v_tier_key TEXT;
    v_slot_key TEXT;
    v_new_layout JSONB;
    v_modified BOOLEAN;
    v_new_array JSONB;
    v_target_id INT;
BEGIN
    -- Xác định variant_id cần loại bỏ khỏi kệ hàng
    IF TG_OP = 'DELETE' THEN
        v_target_id := OLD.variant_id;
    ELSIF TG_OP = 'UPDATE' THEN
        -- Chỉ kích hoạt khi trạng thái is_deleted chuyển từ false -> true (Xóa mềm)
        IF OLD.is_deleted = false AND NEW.is_deleted = true THEN
            v_target_id := NEW.variant_id;
        ELSE
            -- Không phải hành động xóa mềm -> Bỏ qua không xử lý
            RETURN NEW;
        END IF;
    END IF;

    -- Lặp qua từng kệ hàng trong kho
    FOR r IN SELECT shelf_id, layout FROM public.shelves LOOP
        v_new_layout := r.layout;
        v_modified := FALSE;

        -- Duyệt qua từng tầng (tier) của kệ
        FOR v_tier_key IN SELECT jsonb_object_keys(r.layout) LOOP
            -- Duyệt qua từng ô chứa giày (slot) trong tầng
            FOR v_slot_key IN SELECT jsonb_object_keys(r.layout -> v_tier_key) LOOP

                -- Trích xuất mảng JSONB dưới dạng TEXT (loại bỏ dấu ngoặc kép của String nếu có)
                -- Lọc bỏ phần tử trùng với v_target_id và gom lại thành mảng JSONB mới
                SELECT jsonb_agg(elem::int) INTO v_new_array
                FROM jsonb_array_elements_text(r.layout -> v_tier_key -> v_slot_key) AS elem
                WHERE elem::int != v_target_id;

                -- Nếu mảng mới trống (tất cả giày bị lọc bỏ hoặc mảng ban đầu rỗng)
                IF v_new_array IS NULL THEN
                    v_new_array := '[]'::jsonb;
                END IF;

                -- So sánh độ dài: Nếu có sự thay đổi về số lượng giày trong ô
                IF jsonb_array_length(r.layout -> v_tier_key -> v_slot_key) != jsonb_array_length(v_new_array) THEN
                    v_new_layout := jsonb_set(v_new_layout, ARRAY[v_tier_key, v_slot_key], v_new_array);
                    v_modified := TRUE;
                END IF;
            END LOOP;
        END LOOP;

        -- Nếu layout của kệ này có sự thay đổi -> Tiến hành cập nhật Database
        IF v_modified THEN
            UPDATE public.shelves
            SET layout = v_new_layout
            WHERE shelf_id = r.shelf_id;
        END IF;
    END LOOP;

    -- Trả về kết quả để hoàn tất giao dịch
    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    ELSE
        RETURN NEW;
    END IF;
END;
$$;


--
-- Name: fn_log_system_changes(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_log_system_changes() RETURNS trigger
    LANGUAGE plpgsql
    AS $_$
DECLARE
    v_user_id INT;
    v_pk_col TEXT;
    v_target_id INT;
BEGIN
    -- Lấy ID user từ session PHP truyền xuống (an toàn)
    BEGIN
        v_user_id := COALESCE(current_setting('audit.user_id', true), '0')::INT;
    EXCEPTION WHEN OTHERS THEN
        v_user_id := 0;
    END;

    -- Lấy tên cột khóa chính
    v_pk_col := public.get_primary_key_column(TG_TABLE_NAME::TEXT);

    -- Chỉ thực hiện nếu bảng có khóa chính
    IF v_pk_col IS NOT NULL THEN
        BEGIN
            IF (TG_OP = 'INSERT') THEN
                EXECUTE format('SELECT ($1).%I::text::int', v_pk_col) USING NEW INTO v_target_id;
                INSERT INTO public.system_audit_logs (user_id, action_type, table_name, target_id, new_data)
                VALUES (v_user_id, 'INSERT', TG_TABLE_NAME, v_target_id, row_to_json(NEW));

            ELSIF (TG_OP = 'UPDATE') THEN
                EXECUTE format('SELECT ($1).%I::text::int', v_pk_col) USING NEW INTO v_target_id;
                INSERT INTO public.system_audit_logs (user_id, action_type, table_name, target_id, old_data, new_data)
                VALUES (v_user_id, 'UPDATE', TG_TABLE_NAME, v_target_id, row_to_json(OLD), row_to_json(NEW));

            ELSIF (TG_OP = 'DELETE') THEN
                EXECUTE format('SELECT ($1).%I::text::int', v_pk_col) USING OLD INTO v_target_id;
                INSERT INTO public.system_audit_logs (user_id, action_type, table_name, target_id, old_data)
                VALUES (v_user_id, 'DELETE', TG_TABLE_NAME, v_target_id, row_to_json(OLD));
            END IF;
        EXCEPTION WHEN OTHERS THEN
            -- Lỗi ghi log sẽ không chặn lệnh chính (Update/Delete) của bồ
            RAISE NOTICE 'Audit Log Error: %', SQLERRM;
        END;
    END IF;

    -- Trả về giá trị phù hợp để lệnh chính tiếp tục
    IF (TG_OP = 'DELETE') THEN RETURN OLD; ELSE RETURN NEW; END IF;
END;
$_$;


--
-- Name: get_primary_key_column(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.get_primary_key_column(p_table_name text) RETURNS text
    LANGUAGE plpgsql
    AS $$
DECLARE
    pk_column TEXT;
BEGIN
    SELECT a.attname INTO pk_column
    FROM   pg_index i
    JOIN   pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY(i.indkey)
    WHERE  i.indrelid = p_table_name::regclass AND i.indisprimary;
    RETURN pk_column;
EXCEPTION WHEN OTHERS THEN
    RETURN NULL;
END;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: categories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.categories (
    category_id integer NOT NULL,
    category_name character varying(100) NOT NULL,
    description text,
    created_by integer,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    is_deleted boolean DEFAULT false,
    logo character varying(255) DEFAULT NULL::character varying,
    status boolean DEFAULT true,
    supplier_id integer
);


--
-- Name: categories_category_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.categories_category_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: categories_category_id_seq1; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.categories ALTER COLUMN category_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.categories_category_id_seq1
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: documents; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.documents (
    document_id integer NOT NULL,
    ticket_id integer NOT NULL,
    document_type character varying(50) NOT NULL,
    document_code character varying(100),
    file_name character varying(255) NOT NULL,
    file_path character varying(500) NOT NULL,
    uploaded_by integer,
    uploaded_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    note text,
    CONSTRAINT documents_type_check CHECK (((document_type)::text = ANY (ARRAY[('HOA_DON_NHAP_HANG'::character varying)::text, ('CHUNG_TU_THANH_TOAN'::character varying)::text, ('BIEN_BAN_NHAN_HANG'::character varying)::text, ('KHAC'::character varying)::text])))
);


--
-- Name: documents_document_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.documents ALTER COLUMN document_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.documents_document_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: product_variants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.product_variants (
    variant_id integer NOT NULL,
    product_id integer NOT NULL,
    size character varying(10) NOT NULL,
    color character varying(50) NOT NULL,
    is_deleted boolean DEFAULT false,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    stock integer DEFAULT 0,
    status boolean DEFAULT true,
    sku character varying(50),
    reserved_stock integer DEFAULT 0,
    import_price numeric(15,2) DEFAULT 0 NOT NULL,
    CONSTRAINT product_variants_import_price_check CHECK ((import_price >= (0)::numeric))
);


--
-- Name: product_variants_variant_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.product_variants_variant_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: product_variants_variant_id_seq1; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.product_variants ALTER COLUMN variant_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.product_variants_variant_id_seq1
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: products; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.products (
    product_id integer NOT NULL,
    product_name character varying(150) NOT NULL,
    category_id integer NOT NULL,
    is_deleted boolean DEFAULT false,
    created_by integer,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    product_image character varying(255),
    status boolean DEFAULT true,
    image_embedding public.vector(512)
);


--
-- Name: products_product_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.products_product_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: products_product_id_seq1; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.products ALTER COLUMN product_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.products_product_id_seq1
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: purchase_orders; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.purchase_orders (
    order_id integer NOT NULL,
    order_code character varying(50) NOT NULL,
    supplier_id integer,
    supplier_name character varying(255),
    supplier_address text,
    total_amount numeric(15,2) DEFAULT 0 NOT NULL,
    status character varying(50) DEFAULT 'Đã khởi tạo'::character varying NOT NULL,
    created_by integer,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    note text,
    request_id integer,
    staff_id integer
);


--
-- Name: purchase_orders_order_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.purchase_orders ALTER COLUMN order_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.purchase_orders_order_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: reconciliation_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.reconciliation_records (
    reconciliation_id integer NOT NULL,
    ticket_id integer NOT NULL,
    reconciled_by integer,
    result character varying(50) NOT NULL,
    reconciled_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    note text,
    reconciliation_code character varying(50),
    CONSTRAINT reconciliation_result_check CHECK (((result)::text = ANY (ARRAY[('Khớp dữ liệu'::character varying)::text, ('Không khớp dữ liệu'::character varying)::text])))
);


--
-- Name: reconciliation_records_reconciliation_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.reconciliation_records ALTER COLUMN reconciliation_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.reconciliation_records_reconciliation_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: request_details; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.request_details (
    detail_id integer NOT NULL,
    request_id integer NOT NULL,
    variant_id integer NOT NULL,
    quantity integer NOT NULL,
    unit_price numeric(14,2) DEFAULT 0 NOT NULL,
    supplier_id integer,
    CONSTRAINT request_details_quantity_check CHECK ((quantity > 0))
);


--
-- Name: request_details_detail_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.request_details ALTER COLUMN detail_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.request_details_detail_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: requests; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.requests (
    request_id integer NOT NULL,
    request_code character varying(50) NOT NULL,
    request_type character varying(20) DEFAULT 'IMPORT'::character varying NOT NULL,
    supplier_id integer,
    supplier_name character varying(255),
    manager_id integer,
    approved_id integer,
    approved_at timestamp without time zone,
    status character varying(50) DEFAULT 'Chờ duyệt'::character varying NOT NULL,
    note text,
    is_deleted boolean DEFAULT false NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    buyer_unit character varying(255) DEFAULT 'Cửa hàng Giày'::character varying,
    buyer_address text DEFAULT '12 Nguyễn Văn Bảo, P. Hạnh Thông, TP.HCM'::text,
    export_type character varying(150) DEFAULT 'Xuất kho kiêm vận chuyển nội bộ'::character varying,
    receiver_address text,
    CONSTRAINT requests_request_type_check CHECK (((request_type)::text = ANY (ARRAY[('IMPORT'::character varying)::text, ('EXPORT'::character varying)::text])))
);


--
-- Name: requests_request_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.requests ALTER COLUMN request_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.requests_request_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: shelves; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.shelves (
    shelf_id integer NOT NULL,
    shelf_name character varying(50) NOT NULL,
    total_tiers integer DEFAULT 4,
    slots_per_tier integer DEFAULT 6,
    max_capacity_per_slot integer DEFAULT 4,
    layout jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    is_deleted boolean DEFAULT true,
    status boolean DEFAULT true
);


--
-- Name: shelves_shelf_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.shelves ALTER COLUMN shelf_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.shelves_shelf_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: shelves_shelf_id_seq1; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.shelves_shelf_id_seq1
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: suppliers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.suppliers (
    supplier_id integer NOT NULL,
    supplier_name character varying(255) NOT NULL,
    address text,
    is_deleted boolean DEFAULT false,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    phone character varying(30),
    status boolean DEFAULT true NOT NULL
);


--
-- Name: suppliers_supplier_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.suppliers ALTER COLUMN supplier_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.suppliers_supplier_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: system_audit_logs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.system_audit_logs (
    audit_id integer NOT NULL,
    user_id integer,
    action_type character varying(20),
    table_name character varying(50),
    target_id integer,
    old_data jsonb,
    new_data jsonb,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP
);


--
-- Name: system_audit_logs_audit_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.system_audit_logs ALTER COLUMN audit_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.system_audit_logs_audit_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: ticket_details; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ticket_details (
    detail_id integer NOT NULL,
    ticket_id integer NOT NULL,
    variant_id integer NOT NULL,
    quantity integer NOT NULL,
    processed_qty integer DEFAULT 0,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    qr_code text,
    note text,
    is_diff boolean DEFAULT false,
    CONSTRAINT ticket_details_quantity_check CHECK ((quantity > 0))
);


--
-- Name: ticket_details_detail_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.ticket_details ALTER COLUMN detail_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.ticket_details_detail_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: ticket_import_temp; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ticket_import_temp (
    temp_id integer NOT NULL,
    ticket_id integer NOT NULL,
    variant_id integer NOT NULL,
    expected_qty integer NOT NULL,
    actual_qty integer DEFAULT 0,
    scanned_image text,
    status character varying(50) DEFAULT 'PENDING'::character varying,
    discrepancy_type character varying(20) DEFAULT 'MATCH'::character varying,
    note text,
    staff_id integer,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    putaway_locations jsonb,
    is_diff boolean DEFAULT false,
    qr_code text
);


--
-- Name: ticket_import_temp_temp_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.ticket_import_temp ALTER COLUMN temp_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.ticket_import_temp_temp_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: tickets; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tickets (
    ticket_id integer NOT NULL,
    ticket_code character varying(50),
    ticket_type character varying(20) NOT NULL,
    status character varying(50) DEFAULT 'Chờ xử lý'::character varying,
    manager_id integer NOT NULL,
    staff_id integer,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    batch_code character varying(100),
    completed_at timestamp without time zone,
    is_deleted boolean DEFAULT false,
    is_diff boolean DEFAULT false,
    supplier_name character varying(255),
    parent_ticket_id integer,
    note text,
    supplier_id integer,
    accountant_id integer,
    order_id integer,
    request_id integer,
    CONSTRAINT tickets_status_check CHECK (((status)::text = ANY (ARRAY[('Chờ xử lý'::character varying)::text, ('Chờ nhập hàng'::character varying)::text, ('Đang xử lý'::character varying)::text, ('Tạm ngừng'::character varying)::text, ('Chờ lập biên bản'::character varying)::text, ('Đã nhập'::character varying)::text, ('Có sai lệch'::character varying)::text, ('Đã hoàn thành'::character varying)::text]))),
    CONSTRAINT tickets_ticket_type_check CHECK (((ticket_type)::text = ANY (ARRAY[('IMPORT'::character varying)::text, ('EXPORT'::character varying)::text])))
);


--
-- Name: tickets_ticket_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.tickets ALTER COLUMN ticket_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.tickets_ticket_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: transactions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.transactions (
    transaction_id integer NOT NULL,
    transaction_type character varying(20) NOT NULL,
    variant_id integer NOT NULL,
    quantity integer NOT NULL,
    user_id integer,
    reference_id character varying(50),
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT transactions_quantity_check CHECK ((quantity > 0)),
    CONSTRAINT transactions_transaction_type_check CHECK (((transaction_type)::text = ANY (ARRAY[('IMPORT'::character varying)::text, ('EXPORT'::character varying)::text])))
);


--
-- Name: transactions_transaction_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.transactions_transaction_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: transactions_transaction_id_seq1; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.transactions ALTER COLUMN transaction_id ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.transactions_transaction_id_seq1
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: users; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.users (
    user_id integer NOT NULL,
    password_hash character varying(255) NOT NULL,
    full_name character varying(100),
    role character varying(20) NOT NULL,
    status boolean DEFAULT true,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    is_deleted boolean DEFAULT false,
    phone_number character varying(20),
    address text,
    CONSTRAINT users_role_check CHECK (((role)::text = ANY (ARRAY[('ADMIN'::character varying)::text, ('OWNER'::character varying)::text, ('ACCOUNTANT'::character varying)::text, ('MANAGER'::character varying)::text, ('STAFF'::character varying)::text])))
);


--
-- Name: users_user_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.users_user_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: warehouse_record_details; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.warehouse_record_details (
    record_detail_id integer NOT NULL,
    record_id integer NOT NULL,
    variant_id integer NOT NULL,
    expected_qty integer DEFAULT 0 NOT NULL,
    actual_qty integer DEFAULT 0 NOT NULL,
    note text,
    CONSTRAINT warehouse_record_details_actual_qty_check CHECK ((actual_qty >= 0)),
    CONSTRAINT warehouse_record_details_expected_qty_check CHECK ((expected_qty >= 0))
);


--
-- Name: warehouse_record_details_record_detail_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.warehouse_record_details ALTER COLUMN record_detail_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.warehouse_record_details_record_detail_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: warehouse_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.warehouse_records (
    record_id integer NOT NULL,
    record_code character varying(50) NOT NULL,
    record_type character varying(20) DEFAULT 'IMPORT'::character varying NOT NULL,
    ticket_id integer NOT NULL,
    staff_id integer,
    status character varying(50) DEFAULT 'Đã nhập'::character varying NOT NULL,
    confirmed_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    note text,
    CONSTRAINT warehouse_records_record_type_check CHECK (((record_type)::text = ANY (ARRAY[('IMPORT'::character varying)::text, ('EXPORT'::character varying)::text])))
);


--
-- Name: warehouse_records_record_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.warehouse_records ALTER COLUMN record_id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.warehouse_records_record_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: categories categories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_pkey PRIMARY KEY (category_id);


--
-- Name: documents documents_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.documents
    ADD CONSTRAINT documents_pkey PRIMARY KEY (document_id);


--
-- Name: product_variants product_variants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_variants
    ADD CONSTRAINT product_variants_pkey PRIMARY KEY (variant_id);


--
-- Name: product_variants product_variants_sku_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_variants
    ADD CONSTRAINT product_variants_sku_key UNIQUE (sku);


--
-- Name: products products_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.products
    ADD CONSTRAINT products_pkey PRIMARY KEY (product_id);


--
-- Name: purchase_orders purchase_orders_order_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.purchase_orders
    ADD CONSTRAINT purchase_orders_order_code_key UNIQUE (order_code);


--
-- Name: purchase_orders purchase_orders_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.purchase_orders
    ADD CONSTRAINT purchase_orders_pkey PRIMARY KEY (order_id);


--
-- Name: reconciliation_records reconciliation_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reconciliation_records
    ADD CONSTRAINT reconciliation_records_pkey PRIMARY KEY (reconciliation_id);


--
-- Name: reconciliation_records reconciliation_records_reconciliation_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reconciliation_records
    ADD CONSTRAINT reconciliation_records_reconciliation_code_key UNIQUE (reconciliation_code);


--
-- Name: request_details request_details_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.request_details
    ADD CONSTRAINT request_details_pkey PRIMARY KEY (detail_id);


--
-- Name: requests requests_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.requests
    ADD CONSTRAINT requests_pkey PRIMARY KEY (request_id);


--
-- Name: requests requests_request_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.requests
    ADD CONSTRAINT requests_request_code_key UNIQUE (request_code);


--
-- Name: shelves shelves_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shelves
    ADD CONSTRAINT shelves_pkey PRIMARY KEY (shelf_id);


--
-- Name: shelves shelves_shelf_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.shelves
    ADD CONSTRAINT shelves_shelf_name_key UNIQUE (shelf_name);


--
-- Name: suppliers suppliers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.suppliers
    ADD CONSTRAINT suppliers_pkey PRIMARY KEY (supplier_id);


--
-- Name: system_audit_logs system_audit_logs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.system_audit_logs
    ADD CONSTRAINT system_audit_logs_pkey PRIMARY KEY (audit_id);


--
-- Name: ticket_details ticket_details_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ticket_details
    ADD CONSTRAINT ticket_details_pkey PRIMARY KEY (detail_id);


--
-- Name: ticket_import_temp ticket_import_temp_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ticket_import_temp
    ADD CONSTRAINT ticket_import_temp_pkey PRIMARY KEY (temp_id);


--
-- Name: tickets tickets_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_pkey PRIMARY KEY (ticket_id);


--
-- Name: tickets tickets_ticket_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_ticket_code_key UNIQUE (ticket_code);


--
-- Name: transactions transactions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.transactions
    ADD CONSTRAINT transactions_pkey PRIMARY KEY (transaction_id);


--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (user_id);


--
-- Name: warehouse_record_details warehouse_record_details_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.warehouse_record_details
    ADD CONSTRAINT warehouse_record_details_pkey PRIMARY KEY (record_detail_id);


--
-- Name: warehouse_records warehouse_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.warehouse_records
    ADD CONSTRAINT warehouse_records_pkey PRIMARY KEY (record_id);


--
-- Name: warehouse_records warehouse_records_record_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.warehouse_records
    ADD CONSTRAINT warehouse_records_record_code_key UNIQUE (record_code);


--
-- Name: idx_categories_supplier_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_categories_supplier_id ON public.categories USING btree (supplier_id);


--
-- Name: idx_documents_ticket_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_documents_ticket_id ON public.documents USING btree (ticket_id);


--
-- Name: idx_documents_type; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_documents_type ON public.documents USING btree (document_type);


--
-- Name: idx_purchase_orders_request; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_purchase_orders_request ON public.purchase_orders USING btree (request_id);


--
-- Name: idx_reconciliation_records_ticket_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_reconciliation_records_ticket_id ON public.reconciliation_records USING btree (ticket_id);


--
-- Name: idx_request_details_req; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_request_details_req ON public.request_details USING btree (request_id);


--
-- Name: idx_requests_type_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_requests_type_status ON public.requests USING btree (request_type, status);


--
-- Name: idx_tickets_order; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tickets_order ON public.tickets USING btree (order_id);


--
-- Name: idx_tickets_parent_ticket_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tickets_parent_ticket_id ON public.tickets USING btree (parent_ticket_id);


--
-- Name: idx_tickets_status_type; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_tickets_status_type ON public.tickets USING btree (ticket_type, status);


--
-- Name: idx_warehouse_record_details_rec; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_warehouse_record_details_rec ON public.warehouse_record_details USING btree (record_id);


--
-- Name: idx_warehouse_records_staff; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_warehouse_records_staff ON public.warehouse_records USING btree (staff_id);


--
-- Name: idx_warehouse_records_ticket; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_warehouse_records_ticket ON public.warehouse_records USING btree (ticket_id);


--
-- Name: idx_warehouse_records_type; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_warehouse_records_type ON public.warehouse_records USING btree (record_type);


--
-- Name: unique_category_name_active; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX unique_category_name_active ON public.categories USING btree (category_name) WHERE (is_deleted = false);


--
-- Name: categories trg_audit_categories; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_categories AFTER INSERT OR DELETE OR UPDATE ON public.categories FOR EACH ROW EXECUTE FUNCTION public.fn_log_system_changes();


--
-- Name: documents trg_audit_documents; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_documents AFTER INSERT OR DELETE OR UPDATE ON public.documents FOR EACH ROW EXECUTE FUNCTION public.fn_log_system_changes();


--
-- Name: product_variants trg_audit_product_variants; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_product_variants AFTER INSERT OR DELETE OR UPDATE ON public.product_variants FOR EACH ROW EXECUTE FUNCTION public.fn_log_system_changes();


--
-- Name: products trg_audit_products; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_products AFTER INSERT OR DELETE OR UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION public.fn_log_system_changes();


--
-- Name: reconciliation_records trg_audit_reconciliation_records; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_reconciliation_records AFTER INSERT OR DELETE OR UPDATE ON public.reconciliation_records FOR EACH ROW EXECUTE FUNCTION public.fn_log_system_changes();


--
-- Name: ticket_details trg_audit_ticket_details; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_ticket_details AFTER INSERT OR DELETE OR UPDATE ON public.ticket_details FOR EACH ROW EXECUTE FUNCTION public.fn_log_system_changes();


--
-- Name: tickets trg_audit_tickets; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_tickets AFTER INSERT OR DELETE OR UPDATE ON public.tickets FOR EACH ROW EXECUTE FUNCTION public.fn_log_system_changes();


--
-- Name: users trg_audit_users; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_users AFTER INSERT OR DELETE OR UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION public.fn_log_system_changes();


--
-- Name: product_variants trg_clean_shelf_layout_on_delete; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_clean_shelf_layout_on_delete AFTER DELETE OR UPDATE ON public.product_variants FOR EACH ROW EXECUTE FUNCTION public.fn_clean_variant_from_shelves();


--
-- Name: categories categories_supplier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_supplier_id_fkey FOREIGN KEY (supplier_id) REFERENCES public.suppliers(supplier_id) ON DELETE SET NULL;


--
-- Name: documents documents_ticket_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.documents
    ADD CONSTRAINT documents_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.tickets(ticket_id) ON DELETE CASCADE;


--
-- Name: documents documents_uploaded_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.documents
    ADD CONSTRAINT documents_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.users(user_id) ON DELETE SET NULL;


--
-- Name: categories fk_categories_created_by; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT fk_categories_created_by FOREIGN KEY (created_by) REFERENCES public.users(user_id);


--
-- Name: ticket_import_temp fk_temp_staff; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ticket_import_temp
    ADD CONSTRAINT fk_temp_staff FOREIGN KEY (staff_id) REFERENCES public.users(user_id);


--
-- Name: ticket_import_temp fk_temp_ticket; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ticket_import_temp
    ADD CONSTRAINT fk_temp_ticket FOREIGN KEY (ticket_id) REFERENCES public.tickets(ticket_id) ON DELETE CASCADE;


--
-- Name: ticket_import_temp fk_temp_variant; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ticket_import_temp
    ADD CONSTRAINT fk_temp_variant FOREIGN KEY (variant_id) REFERENCES public.product_variants(variant_id);


--
-- Name: product_variants product_variants_product_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.product_variants
    ADD CONSTRAINT product_variants_product_id_fkey FOREIGN KEY (product_id) REFERENCES public.products(product_id) ON DELETE CASCADE;


--
-- Name: products products_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.products
    ADD CONSTRAINT products_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.categories(category_id);


--
-- Name: products products_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.products
    ADD CONSTRAINT products_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(user_id);


--
-- Name: purchase_orders purchase_orders_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.purchase_orders
    ADD CONSTRAINT purchase_orders_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(user_id) ON DELETE SET NULL;


--
-- Name: purchase_orders purchase_orders_request_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.purchase_orders
    ADD CONSTRAINT purchase_orders_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.requests(request_id) ON DELETE SET NULL;


--
-- Name: purchase_orders purchase_orders_staff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.purchase_orders
    ADD CONSTRAINT purchase_orders_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.users(user_id);


--
-- Name: purchase_orders purchase_orders_supplier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.purchase_orders
    ADD CONSTRAINT purchase_orders_supplier_id_fkey FOREIGN KEY (supplier_id) REFERENCES public.suppliers(supplier_id) ON DELETE SET NULL;


--
-- Name: reconciliation_records reconciliation_records_reconciled_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reconciliation_records
    ADD CONSTRAINT reconciliation_records_reconciled_by_fkey FOREIGN KEY (reconciled_by) REFERENCES public.users(user_id) ON DELETE SET NULL;


--
-- Name: reconciliation_records reconciliation_records_ticket_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reconciliation_records
    ADD CONSTRAINT reconciliation_records_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.tickets(ticket_id) ON DELETE CASCADE;


--
-- Name: request_details request_details_request_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.request_details
    ADD CONSTRAINT request_details_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.requests(request_id) ON DELETE CASCADE;


--
-- Name: request_details request_details_supplier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.request_details
    ADD CONSTRAINT request_details_supplier_id_fkey FOREIGN KEY (supplier_id) REFERENCES public.suppliers(supplier_id);


--
-- Name: request_details request_details_variant_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.request_details
    ADD CONSTRAINT request_details_variant_id_fkey FOREIGN KEY (variant_id) REFERENCES public.product_variants(variant_id);


--
-- Name: requests requests_approved_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.requests
    ADD CONSTRAINT requests_approved_id_fkey FOREIGN KEY (approved_id) REFERENCES public.users(user_id);


--
-- Name: requests requests_manager_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.requests
    ADD CONSTRAINT requests_manager_id_fkey FOREIGN KEY (manager_id) REFERENCES public.users(user_id);


--
-- Name: requests requests_supplier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.requests
    ADD CONSTRAINT requests_supplier_id_fkey FOREIGN KEY (supplier_id) REFERENCES public.suppliers(supplier_id);


--
-- Name: ticket_details ticket_details_ticket_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ticket_details
    ADD CONSTRAINT ticket_details_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.tickets(ticket_id) ON DELETE CASCADE;


--
-- Name: ticket_details ticket_details_variant_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ticket_details
    ADD CONSTRAINT ticket_details_variant_id_fkey FOREIGN KEY (variant_id) REFERENCES public.product_variants(variant_id);


--
-- Name: tickets tickets_accountant_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_accountant_id_fkey FOREIGN KEY (accountant_id) REFERENCES public.users(user_id) ON DELETE SET NULL;


--
-- Name: tickets tickets_manager_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_manager_id_fkey FOREIGN KEY (manager_id) REFERENCES public.users(user_id);


--
-- Name: tickets tickets_order_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_order_id_fkey FOREIGN KEY (order_id) REFERENCES public.purchase_orders(order_id);


--
-- Name: tickets tickets_parent_ticket_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_parent_ticket_id_fkey FOREIGN KEY (parent_ticket_id) REFERENCES public.tickets(ticket_id) ON DELETE SET NULL;


--
-- Name: tickets tickets_request_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.requests(request_id) ON DELETE RESTRICT;


--
-- Name: tickets tickets_staff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.users(user_id);


--
-- Name: tickets tickets_supplier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_supplier_id_fkey FOREIGN KEY (supplier_id) REFERENCES public.suppliers(supplier_id) ON DELETE SET NULL;


--
-- Name: transactions transactions_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.transactions
    ADD CONSTRAINT transactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(user_id);


--
-- Name: transactions transactions_variant_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.transactions
    ADD CONSTRAINT transactions_variant_id_fkey FOREIGN KEY (variant_id) REFERENCES public.product_variants(variant_id) ON DELETE CASCADE;


--
-- Name: warehouse_record_details warehouse_record_details_record_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.warehouse_record_details
    ADD CONSTRAINT warehouse_record_details_record_id_fkey FOREIGN KEY (record_id) REFERENCES public.warehouse_records(record_id) ON DELETE CASCADE;


--
-- Name: warehouse_record_details warehouse_record_details_variant_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.warehouse_record_details
    ADD CONSTRAINT warehouse_record_details_variant_id_fkey FOREIGN KEY (variant_id) REFERENCES public.product_variants(variant_id);


--
-- Name: warehouse_records warehouse_records_staff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.warehouse_records
    ADD CONSTRAINT warehouse_records_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.users(user_id) ON DELETE SET NULL;


--
-- Name: warehouse_records warehouse_records_ticket_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.warehouse_records
    ADD CONSTRAINT warehouse_records_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.tickets(ticket_id) ON DELETE CASCADE;


--
-- PostgreSQL database dump complete
--
