/*-
 * Copyright (c) 2023 elementary LLC. (https://elementary.io)
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *
 */

void add_card_tests () {
    Test.add_func ("/detect_card_type/amex", () => {
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("375556917985515"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.AMERICAN_EXPRESS);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("378282246310005"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.AMERICAN_EXPRESS);
    });

    Test.add_func ("/detect_card_type/diners_club", () => {
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("30569309025904"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.DINERS_CLUB);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("36050234196908"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.DINERS_CLUB);
    });

    Test.add_func ("/detect_card_type/visa", () => {
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("4716461583322103"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.VISA);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("4716989580001715211"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.VISA);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("4716221051885662"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.VISA);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("4929722653797141"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.VISA);
    });

    Test.add_func ("/detect_card_type/mastercard", () => {
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("5555555555554444"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("5105105105105100"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223000048400011"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223016768739313"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223026768739312"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223036768739311"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223046768739310"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223056768739319"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223066768739318"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223076768739317"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223086768739316"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223096768739315"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223806768739314"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223816768739313"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2223826768739312"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("5398228707871527"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2222155765072228"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2225855203075256"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2718760626256570"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("2720428011723762"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.MASTERCARD);
    });

    Test.add_func ("/detect_card_type/jcb", () => {
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("3530111333300000"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.JCB);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("3566002020360505"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.JCB);
    });

    Test.add_func ("/detect_card_type/discover", () => {
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6011111111111117"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.DISCOVER);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6011000990139424"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.DISCOVER);
    });

    Test.add_func ("/detect_card_type/unionpay", () => {
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6228223624220258"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.UNIONPAY);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6226050967750613"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.UNIONPAY);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6234917882863855"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.UNIONPAY);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6234698580215388"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.UNIONPAY);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6246281879460688"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.UNIONPAY);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6263892624162870"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.UNIONPAY);
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("6283875070985593"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.UNIONPAY);
    });

    Test.add_func ("/detect_card_type/unknown", () => {
        assert_cmpint (AppCenterCore.CardUtils.detect_card_type ("1234567890123456"), CompareOperator.EQ, AppCenterCore.CardUtils.CardType.UNKNOWN);
    });

    Test.add_func ("/is_card_valid/valid_numbers", () => {
        assert_true (AppCenterCore.CardUtils.is_card_valid ("375556917985515"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("378282246310005"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("30569309025904"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("36050234196908"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("4716461583322103"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("4716989580001715211"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("4716221051885662"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("4929722653797141"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("5555555555554444"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("5105105105105100"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223000048400011"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223016768739313"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223026768739312"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223036768739311"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223046768739310"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223056768739319"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223066768739318"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223076768739317"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223086768739316"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2223096768739315"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("5398228707871527"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2222155765072228"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2225855203075256"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2718760626256570"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("2720428011723762"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("3530111333300000"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("3566002020360505"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6011111111111117"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6011000990139424"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6228223624220258"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6226050967750613"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6234917882863855"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6234698580215388"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6246281879460688"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6263892624162870"));
        assert_true (AppCenterCore.CardUtils.is_card_valid ("6283875070985593"));
    });

    Test.add_func ("/is_card_valid/invalid_numbers", () => {
        assert_false (AppCenterCore.CardUtils.is_card_valid ("1234567890123456"));
        assert_false (AppCenterCore.CardUtils.is_card_valid ("2223806768739314"));
        assert_false (AppCenterCore.CardUtils.is_card_valid ("2223816768739313"));
        assert_false (AppCenterCore.CardUtils.is_card_valid ("2223826768739312"));
    });

    Test.add_func ("/is_card_valid/short", () => {
        assert_false (AppCenterCore.CardUtils.is_card_valid ("41111111111"));
    });

    Test.add_func ("/is_card_valid/empty", () => {
        assert_false (AppCenterCore.CardUtils.is_card_valid (""));
    });
}
