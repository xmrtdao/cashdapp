import unittest
from ppi_reference import INDEX_SCALE, PPIInputError, adjusted_benefit_limit, calculate_geometric_index, publication_payload

class GeometricIndexTests(unittest.TestCase):
    def test_unchanged_basket(self):
        rows = [{"item_id":"rice","base_price":"2","current_price":"2","weight":"0.6"},
                {"item_id":"milk","base_price":"1.5","current_price":"1.5","weight":"0.4"}]
        self.assertEqual(calculate_geometric_index(rows), INDEX_SCALE)
    def test_uniform_increase(self):
        rows = [{"item_id":"rice","base_price":100,"current_price":110,"weight":1},
                {"item_id":"milk","base_price":50,"current_price":55,"weight":3}]
        self.assertEqual(calculate_geometric_index(rows), 110_000_000)
    def test_weight_scale_invariance(self):
        rows = [{"item_id":"a","base_price":10,"current_price":12,"weight":1},
                {"item_id":"b","base_price":10,"current_price":9,"weight":2}]
        scaled = [dict(r, weight=r["weight"] * 100) for r in rows]
        self.assertEqual(calculate_geometric_index(rows), calculate_geometric_index(scaled))
    def test_duplicate_rejected(self):
        row = {"item_id":"a","base_price":1,"current_price":1,"weight":1}
        with self.assertRaises(PPIInputError): calculate_geometric_index([row, row])
    def test_zero_weight_rejected(self):
        with self.assertRaises(PPIInputError):
            calculate_geometric_index([{"item_id":"a","base_price":1,"current_price":2,"weight":0}])
    def test_nonpositive_price_rejected(self):
        with self.assertRaises(PPIInputError):
            calculate_geometric_index([{"item_id":"a","base_price":0,"current_price":2,"weight":1}])

class BenefitCalculatorTests(unittest.TestCase):
    def test_integer_rounding_matches_solidity(self):
        self.assertEqual(adjusted_benefit_limit(base_limit=1_000_000, baseline_index=100_000_000,
            current_index=112_345_678, minimum_multiplier_bps=8_000, maximum_multiplier_bps=15_000), 1_123_456)
    def test_cap(self):
        self.assertEqual(adjusted_benefit_limit(base_limit=1000, baseline_index=100, current_index=500,
            minimum_multiplier_bps=8000, maximum_multiplier_bps=12000), 1200)
    def test_floor(self):
        self.assertEqual(adjusted_benefit_limit(base_limit=1000, baseline_index=200, current_index=100,
            minimum_multiplier_bps=8000, maximum_multiplier_bps=15000), 800)

class PublicationPayloadTests(unittest.TestCase):
    def test_payload(self):
        h0, h1 = "0x" + "00"*32, "0x" + "11"*32
        p = publication_payload(basket_id="essentials-v1", geography_id="CR-ALAJUELA",
            index_value=101_250_000, version=1, observed_at=1_800_000_000,
            published_at=1_800_000_100, valid_until=1_800_086_500,
            methodology_hash=h0, source_set_hash=h1)
        self.assertEqual(p["index_value"], 101_250_000)
    def test_bad_timestamp_order(self):
        h = "0x" + "11"*32
        with self.assertRaises(PPIInputError):
            publication_payload(basket_id="b", geography_id="g", index_value=100, version=1,
                observed_at=200, published_at=100, valid_until=300, methodology_hash=h, source_set_hash=h)

if __name__ == "__main__": unittest.main()
