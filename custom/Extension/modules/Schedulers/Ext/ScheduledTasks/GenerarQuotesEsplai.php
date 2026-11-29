<?php

array_push($job_strings, 'GenerarQuotesEsplai');

/**
 * Genera un rebut (AOS_Invoices) per família amb les quotes de les activitats
 * en curs dels seus infants/joves. Aplica un 5% de descompte a partir del 2n
 * infant/jove dins de cada activitat.
 *
 * Idempotent per mes: si ja existeix un rebut "Quota MM/AAAA" per a la família,
 * no en crea un altre (el planificador pot executar-se més d'una vegada).
 */
function GenerarQuotesEsplai()
{
    // --- CONFIGURACIÓ DE CAMPS I MÒDULS ---
    $modulActivitats = 'esmod_Activitats'; // Revisa que coincideixi amb el nom de carpeta a modules/
    $relacioContactActivitat = 'esmod_activitats_contacts_1';

    $campRol = 'rol_persona_c';
    $valorRolInfant = 'infant_jove';

    $campEstatActivitat = 'estat_c';
    $valorEstatActiva = 'en curs';
    $campImportActivitat = 'quota_c';

    $descompteGermans = 0.05; // 5% a partir del 2n germà a la mateixa activitat
    // --------------------------------------

    $periode = date('m/Y');

    $accountsBean = BeanFactory::newBean('Accounts');
    $families = $accountsBean->get_full_list('accounts.name ASC', "accounts.deleted = 0");

    if (empty($families)) {
        return true;
    }

    foreach ($families as $familia) {
        // 0. Si ja hi ha rebut d'aquest mes per a la família, no en tornem a crear
        $existent = BeanFactory::newBean('AOS_Invoices');
        $jaExisteix = $existent->get_full_list(
            '',
            "aos_invoices.billing_account_id = " . $GLOBALS['db']->quoted($familia->id)
            . " AND aos_invoices.name LIKE " . $GLOBALS['db']->quoted('Quota ' . $periode . '%')
            . " AND aos_invoices.deleted = 0"
        );
        if (!empty($jaExisteix)) {
            continue;
        }

        // 1. Obtenir totes les Persones (Contacts) vinculades a la Família
        $persones = $familia->get_linked_beans('contacts', 'Contact');
        if (empty($persones)) {
            continue;
        }

        // Agrupem per activitat: $activitatsPerFamilia[id_activitat] = ['activitat' => $bean, 'infants' => [...]]
        $activitatsPerFamilia = array();

        foreach ($persones as $persona) {
            // Filtrar només pel rol 'infant_jove'
            if (!isset($persona->$campRol) || $persona->$campRol !== $valorRolInfant) {
                continue;
            }

            // Obtenir les activitats vinculades a aquest infant/jove
            $activitats = $persona->get_linked_beans($relacioContactActivitat, $modulActivitats);
            if (empty($activitats)) {
                continue;
            }

            foreach ($activitats as $activitat) {
                // Filtrar només les activitats amb estat 'en curs'
                if (!isset($activitat->$campEstatActivitat) || $activitat->$campEstatActivitat !== $valorEstatActiva) {
                    continue;
                }

                $actId = $activitat->id;
                if (!isset($activitatsPerFamilia[$actId])) {
                    $activitatsPerFamilia[$actId] = array(
                        'activitat' => $activitat,
                        'infants' => array()
                    );
                }

                $activitatsPerFamilia[$actId]['infants'][$persona->id] = $persona;
            }
        }

        // Si cap infant/jove de la família té activitats en curs, passem a la següent família
        if (empty($activitatsPerFamilia)) {
            continue;
        }

        // 2. Crear la capçalera del Rebut (AOS_Invoices)
        $rebut = BeanFactory::newBean('AOS_Invoices');
        $rebut->name = "Quota " . $periode . " - " . $familia->name;
        $rebut->billing_account_id = $familia->id;
        $rebut->status = 'Unpaid';
        $rebut->invoice_date = date('Y-m-d');
        $rebut->due_date = date('Y-m-d', strtotime('+7 days'));
        $rebut->save();

        // Crear el grup de línies per defecte
        $grup = BeanFactory::newBean('AOS_Line_Item_Groups');
        $grup->name = 'Quotes Activitats';
        $grup->parent_type = 'AOS_Invoices';
        $grup->parent_id = $rebut->id;
        $grup->number = 1;
        $grup->save();

        $totalRebut = 0;
        $numeroLinia = 1;

        // 3. Crear una línia per cada infant i activitat, aplicant el 5% a partir del 2n germà a la mateixa activitat
        foreach ($activitatsPerFamilia as $actId => $dadesActivitat) {
            $activitat = $dadesActivitat['activitat'];
            $infantsInscrits = array_values($dadesActivitat['infants']);
            $importBase = isset($activitat->$campImportActivitat) ? (float) $activitat->$campImportActivitat : 0.0;

            $comptadorGermans = 0;

            foreach ($infantsInscrits as $infant) {
                $comptadorGermans++;
                $importFinal = $importBase;
                $nomCompletInfant = trim($infant->first_name . ' ' . $infant->last_name);
                $concepte = $activitat->name . " - " . $nomCompletInfant;

                if ($comptadorGermans >= 2) {
                    $importFinal = $importFinal * (1 - $descompteGermans);
                    $concepte .= " (Desc. 5% germà/na)";
                }

                $importFinal = round($importFinal, 2);

                // Crear la Service Line dins del Rebut
                $linia = BeanFactory::newBean('AOS_Products_Quotes');
                $linia->name = $concepte;
                $linia->product_qty = 1;
                $linia->product_unit_price = $importFinal;
                $linia->product_list_price = $importBase;
                $linia->product_total_price = $importFinal;
                $linia->vat = '0.0';
                $linia->vat_amt = 0;
                $linia->number = $numeroLinia++;
                $linia->parent_type = 'AOS_Invoices';
                $linia->parent_id = $rebut->id;
                $linia->group_id = $grup->id;
                $linia->save();

                $totalRebut += $importFinal;
            }
        }

        // 4. Actualitzar els totals del Grup i del Rebut
        $grup->total_amt = $totalRebut;
        $grup->subtotal_amount = $totalRebut;
        $grup->total_amount = $totalRebut;
        $grup->save();

        $rebut->subtotal_amount = $totalRebut;
        $rebut->total_amount = $totalRebut;
        $rebut->grand_total = $totalRebut;
        $rebut->save();
    }

    return true;
}
